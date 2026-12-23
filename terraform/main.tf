locals {
  suffix  = "${var.name}-${var.environment}"
  compact = "${var.name}${var.environment}"
  is_prod = var.environment == "prod"

  # Registry and Key Vault names are global, so add a stable suffix per subscription.
  unique = substr(sha1(var.subscription_id), 0, 5)

  # The namespace and service account that the web chart creates.
  workload_subject = "system:serviceaccount:web-${var.environment}:web"

  tags = {
    environment = var.environment
    managed_by  = "terraform"
  }
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.suffix}"
  location = var.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = ["10.20.0.0/16"]
  tags                = local.tags
}

resource "azurerm_subnet" "nodes" {
  name                 = "snet-nodes"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.20.0.0/22"]
  service_endpoints    = ["Microsoft.KeyVault"]
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  retention_in_days   = local.is_prod ? 90 : 30
  tags                = local.tags
}

resource "azurerm_container_registry" "this" {
  name                = "acr${local.compact}${local.unique}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "Standard"
  admin_enabled       = false
  tags                = local.tags
}

# --- Cluster ---------------------------------------------------------------

resource "azurerm_user_assigned_identity" "cluster" {
  name                = "id-aks-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_role_assignment" "cluster_network" {
  scope                = azurerm_subnet.nodes.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
}

# Nodes pull images with their own identity, so access exists before the cluster starts.
resource "azurerm_user_assigned_identity" "kubelet" {
  name                = "id-kubelet-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_role_assignment" "assign_kubelet" {
  scope                = azurerm_user_assigned_identity.kubelet.id
  role_definition_name = "Managed Identity Operator"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.kubelet.principal_id
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = "aks-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = local.suffix
  sku_tier            = local.is_prod ? "Standard" : "Free"

  # Patch versions and node images update on their own; minor versions stay a deliberate change.
  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"

  # Sign-in goes through Entra ID only.
  local_account_disabled            = true
  role_based_access_control_enabled = true
  azure_policy_enabled              = true

  # Pods get Azure tokens by federation, so no client secrets live in the cluster.
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  default_node_pool {
    name                         = "system"
    vm_size                      = var.node_vm_size
    os_disk_type                 = "Ephemeral"
    os_disk_size_gb              = 64
    max_pods                     = 110
    vnet_subnet_id               = azurerm_subnet.nodes.id
    auto_scaling_enabled         = true
    min_count                    = local.is_prod ? 3 : 1
    max_count                    = local.is_prod ? 5 : 2
    zones                        = local.is_prod ? ["1", "2", "3"] : null
    only_critical_addons_enabled = true
    temporary_name_for_rotation  = "systemtmp"

    upgrade_settings {
      max_surge = "33%"
    }
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.cluster.id]
  }

  kubelet_identity {
    client_id                 = azurerm_user_assigned_identity.kubelet.client_id
    object_id                 = azurerm_user_assigned_identity.kubelet.principal_id
    user_assigned_identity_id = azurerm_user_assigned_identity.kubelet.id
  }

  azure_active_directory_role_based_access_control {
    tenant_id              = var.tenant_id
    azure_rbac_enabled     = true
    admin_group_object_ids = var.admin_group_object_ids
  }

  api_server_access_profile {
    authorized_ip_ranges = var.api_server_authorized_ip_ranges
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = "10.244.0.0/16"
    service_cidr        = "10.30.0.0/16"
    dns_service_ip      = "10.30.0.10"
  }

  oms_agent {
    log_analytics_workspace_id      = azurerm_log_analytics_workspace.this.id
    msi_auth_for_monitoring_enabled = true
  }

  key_vault_secrets_provider {
    secret_rotation_enabled = true
  }

  lifecycle {
    # Owned by the patch upgrade channel after creation.
    ignore_changes = [kubernetes_version]
  }

  tags = local.tags

  depends_on = [
    azurerm_role_assignment.cluster_network,
    azurerm_role_assignment.assign_kubelet,
    azurerm_role_assignment.acr_pull,
  ]
}

resource "azurerm_kubernetes_cluster_node_pool" "apps" {
  name                  = "apps"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = var.node_vm_size
  os_disk_type          = "Ephemeral"
  os_disk_size_gb       = 64
  max_pods              = 110
  vnet_subnet_id        = azurerm_subnet.nodes.id
  auto_scaling_enabled  = true
  min_count             = local.is_prod ? 3 : 1
  max_count             = local.is_prod ? 10 : 3
  zones                 = local.is_prod ? ["1", "2", "3"] : null

  upgrade_settings {
    max_surge = "33%"
  }

  tags = local.tags
}

# --- Workload identity and secrets -----------------------------------------

resource "azurerm_key_vault" "this" {
  name                       = "kv-${local.compact}-${local.unique}"
  location                   = azurerm_resource_group.this.location
  resource_group_name        = azurerm_resource_group.this.name
  tenant_id                  = var.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  purge_protection_enabled   = true
  soft_delete_retention_days = local.is_prod ? 90 : 7

  network_acls {
    default_action             = "Deny"
    bypass                     = "AzureServices"
    ip_rules                   = var.api_server_authorized_ip_ranges
    virtual_network_subnet_ids = [azurerm_subnet.nodes.id]
  }

  tags = local.tags
}

resource "azurerm_user_assigned_identity" "web" {
  name                = "id-web-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_federated_identity_credential" "web" {
  name                      = "web"
  user_assigned_identity_id = azurerm_user_assigned_identity.web.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = azurerm_kubernetes_cluster.this.oidc_issuer_url
  subject                   = local.workload_subject
}

resource "azurerm_role_assignment" "web_secrets" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.web.principal_id
}
