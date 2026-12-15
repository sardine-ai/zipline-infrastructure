mock_provider "azurerm" {
  mock_data "azurerm_storage_account" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/teststorage" }
  }
}
mock_provider "azuread" {}
mock_provider "cloudflare" {}
mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "random" {}
mock_provider "tls" {}

# Only the root's own scrape config is asserted here.
override_module {
  target = module.zipline_orchestration
}

variables {
  orchestration = {
    deployment = { customer_name = "test", artifact_prefix = "abfss://zipline-test-artifacts@teststorage.dfs.core.windows.net/zipline/artifacts", zipline_version = "nightly" }
    compute    = { namespaces = [{ name = "zipline-azure" }] }
  }
  azure = {
    location             = "westus2"
    storage_account_name = "teststorage"
    tenant_id            = "00000000-0000-0000-0000-000000000001"
  }
}

# Prometheus anchors relabel regexes, so the namespace keep rule must match whole names.
run "pod_scrape_keeps_hub_and_compute_namespaces" {
  command = plan
  assert {
    condition     = can(regex("^(?:${yamldecode(kubernetes_config_map_v1.ama_metrics_prometheus_config.data["prometheus-config"]).scrape_configs[0].relabel_configs[0].regex})$", "zipline-azure"))
    error_message = "Flink jobs run in the compute namespaces, so the pod scrape job must keep them; otherwise Flink metrics never reach the monitor page."
  }
  assert {
    condition     = can(regex("^(?:${yamldecode(kubernetes_config_map_v1.ama_metrics_prometheus_config.data["prometheus-config"]).scrape_configs[0].relabel_configs[0].regex})$", "zipline-system"))
    error_message = "The hub's pods must still be scraped."
  }
  assert {
    condition     = !can(regex("^(?:${yamldecode(kubernetes_config_map_v1.ama_metrics_prometheus_config.data["prometheus-config"]).scrape_configs[0].relabel_configs[0].regex})$", "kube-system"))
    error_message = "Namespaces outside Zipline must stay out of the pod scrape job."
  }
}
