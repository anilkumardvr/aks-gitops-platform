output "get_credentials" {
  description = "Command that adds the cluster to your kubeconfig."
  value       = "az aks get-credentials --resource-group ${azurerm_resource_group.this.name} --name ${azurerm_kubernetes_cluster.this.name}"
}

output "registry" {
  description = "Container registry login server."
  value       = azurerm_container_registry.this.login_server
}

output "web_identity_client_id" {
  description = "Set this as serviceAccount.clientId in the web chart."
  value       = azurerm_user_assigned_identity.web.client_id
}
