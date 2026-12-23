# Runs against a mocked provider: no Azure login and no cost.
mock_provider "azurerm" {
  # Azure checks the shape of resource IDs, so give the mocks realistic ones.
  mock_resource "azurerm_subnet" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/vnet/subnets/nodes"
    }
  }

  mock_resource "azurerm_log_analytics_workspace" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.OperationalInsights/workspaces/log"
    }
  }

  mock_resource "azurerm_container_registry" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ContainerRegistry/registries/acr"
    }
  }

  mock_resource "azurerm_kubernetes_cluster" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ContainerService/managedClusters/aks"
    }
  }

  mock_resource "azurerm_key_vault" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.KeyVault/vaults/kv"
    }
  }

  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id"
    }
  }
}

variables {
  subscription_id                 = "00000000-0000-0000-0000-000000000000"
  tenant_id                       = "00000000-0000-0000-0000-000000000000"
  admin_group_object_ids          = ["11111111-1111-1111-1111-111111111111"]
  api_server_authorized_ip_ranges = ["203.0.113.10/32"]
}

run "cluster_is_locked_down" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.local_account_disabled
    error_message = "Local accounts must stay disabled."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.workload_identity_enabled && azurerm_kubernetes_cluster.this.oidc_issuer_enabled
    error_message = "Workload identity needs the OIDC issuer."
  }

  assert {
    condition     = !azurerm_container_registry.this.admin_enabled
    error_message = "The registry admin user must stay off."
  }
}

run "dev_stays_small" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.sku_tier == "Free" && azurerm_kubernetes_cluster_node_pool.apps.max_count == 3
    error_message = "Dev should use the free tier and at most three app nodes."
  }
}

run "prod_is_zone_redundant" {
  command = plan

  variables {
    environment = "prod"
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster_node_pool.apps.zones) == 3 && azurerm_kubernetes_cluster_node_pool.apps.min_count >= 3
    error_message = "Prod app nodes must cover three zones."
  }

  assert {
    condition     = azurerm_federated_identity_credential.web.subject == "system:serviceaccount:web-prod:web"
    error_message = "The federated subject must match the chart's service account."
  }
}

run "rejects_open_api_server" {
  command = plan

  variables {
    api_server_authorized_ip_ranges = ["0.0.0.0/0"]
  }

  expect_failures = [var.api_server_authorized_ip_ranges]
}
