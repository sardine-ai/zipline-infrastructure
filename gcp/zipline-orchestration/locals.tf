locals {
  cloud_args_input = merge({
    # Required (no default): project_id, region.
    enable_apis             = true
    cluster_name            = ""
    network                 = ""
    subnet                  = ""
    node_cidr               = ""
    pods_cidr               = ""
    services_cidr           = ""
    enable_private_nodes    = false
    enable_private_endpoint = false
    master_ipv4_cidr_block  = "172.16.0.0/28"
    authorized_networks     = []
    gke_release_channel     = "regular"
    maintenance_window      = "Saturday 02:00-06:00"
    system_machine_type     = "n2-standard-16"
    compute_machine_type    = "c4a-standard-8"
    executor_machine_type   = "c4a-standard-8-lssd"
    autoscaling_profile     = "OPTIMIZE_UTILIZATION"
    storage_class           = "premium-rwo"
    logging_components      = ["APISERVER", "CONTROLLER_MANAGER", "SCHEDULER", "SYSTEM_COMPONENTS", "WORKLOADS"]
    # CADVISOR/KUBELET are what put container_cpu_* / container_memory_* in GMP at all — the
    # AWS stack gets them from the `cadvisor` job in aws/zipline-orchestration/observability.tf,
    # and /monitor/crucible's container CPU-throttling and working-set charts read them.
    monitoring_components             = ["SYSTEM_COMPONENTS", "APISERVER", "SCHEDULER", "CONTROLLER_MANAGER", "STORAGE", "HPA", "POD", "DAEMONSET", "DEPLOYMENT", "STATEFULSET", "CADVISOR", "KUBELET"]
    warehouse_bucket                  = ""
    shared_warehouse_bucket           = ""
    additional_data_buckets           = []
    additional_flink_buckets          = []
    additional_flink_readonly_buckets = []
    spark_libs_bucket                 = ""
    create_spark_libs_bucket          = false
    logs_bucket                       = ""
    artifact_repository               = ""
    extra_secret_ids                  = []
    extra_external_secrets            = []
    auth_secret_id                    = ""
    personnel_emails                  = []
    cmek_key_id                       = ""
    ingress_load_balancer_ip          = ""
    ingress_traffic_policy            = "Cluster"
    gke_deletion_protection           = true
    gke_cost_allocation               = true
    bucket_force_destroy              = false
    # Cloud SQL knobs
    database_name                        = "execution_info"
    database_username                    = "locker_user"
    database_version                     = "POSTGRES_16"
    cloudsql_tier                        = "db-custom-4-16384"
    cloudsql_availability_type           = "REGIONAL"
    cloudsql_edition                     = "ENTERPRISE"
    cloudsql_disk_size                   = 20
    cloudsql_disk_autoresize_limit       = 100
    cloudsql_max_connections             = 300
    cloudsql_backup_retention_days       = 7
    cloudsql_query_insights              = false
    database_deletion_protection         = true
    database_create_final_backup         = true
    database_deny_maintenance_start_date = "2026-01-01"
    database_deny_maintenance_end_date   = "2026-01-14"
    # Bigtable knobs
    bigtable_instance            = ""
    bigtable_zone                = ""
    bigtable_min_nodes           = 1
    bigtable_max_nodes           = 10
    bigtable_cpu_target          = 60
    bigtable_storage_target_gib  = 2560
    bigtable_deletion_protection = true
    secret_deletion_protection   = true
    # Bigtable bulk loader passed to jobs as UPLOADER. "spark" because team output
    # goes to Polaris, which the BigQuery loader can't read.
    kv_bulk_uploader = "spark"
    # DNS / Cloudflare (optional)
    cloudflare_record_name = ""
  }, var.gcp)

  # Bucket names are global, so the default derives from customer_name.
  cloud_args = merge(local.cloud_args_input, {
    warehouse_bucket = try(trimspace(local.cloud_args_input.warehouse_bucket), "") != "" ? local.cloud_args_input.warehouse_bucket : "zipline-${local.name_prefix}-warehouse"
  })

  install                       = try(var.orchestration.install, {})
  default_artifact_prefix       = "gs://zipline-${var.orchestration.deployment.customer_name}-artifacts"
  deployment                    = merge(var.orchestration.deployment, { artifact_prefix = trimspace(try(var.orchestration.deployment.artifact_prefix, "")) != "" ? var.orchestration.deployment.artifact_prefix : local.default_artifact_prefix })
  deploy_fetcher                = try(local.deployment.deploy_fetcher, true)
  name_prefix                   = local.deployment.customer_name
  orchestration_namespace       = try(local.install.namespace, "zipline-system")
  orchestration_service_account = try(var.orchestration.service_account.name, "orchestration-sa")
  cost_tracking                 = try(var.orchestration.cost_tracking, {})
  # On by default; until the billing export exists the daily job fails with a message saying so.
  cost_tracking_enabled = try(local.cost_tracking.enabled, true)
  # The onboarding doc asks customers to export to <cluster project>.billing_export.
  cost_billing_export_dataset = try(local.cost_tracking.billing_export_dataset, "") != "" ? local.cost_tracking.billing_export_dataset : "${local.cloud_args.project_id}.billing_export"
  cost_billing_export_project = split(".", local.cost_billing_export_dataset)[0]

  bigtable_zone          = local.cloud_args.bigtable_zone != "" ? local.cloud_args.bigtable_zone : "${local.cloud_args.region}-a"
  bigtable_instance_name = local.cloud_args.bigtable_instance != "" ? local.cloud_args.bigtable_instance : "zipline-${local.name_prefix}-instance"

  auth_saml_enabled = try(var.orchestration.auth.sso_use_saml, false)
  auth_secret_keys = concat(
    [
      "auth-secret",
      "google-oauth-client-secret",
      "github-oauth-client-secret",
      "microsoft-entra-oauth-client-secret",
      "sso-client-secret",
    ],
    local.auth_saml_enabled ? ["sso-saml-cert"] : [],
  )
  auth_enabled = try(var.orchestration.auth.enabled, false)
  # Prefer gcp.auth_secret_id, fall back to orchestration.auth.secrets_arn
  # (named "arn" for AWS parity in the shared schema; it's a Secret Manager
  # id here).
  auth_secret_id = try(coalesce(
    try(local.cloud_args.auth_secret_id, ""),
    try(var.orchestration.auth.secrets_arn, ""),
  ), "")

  hub_image           = try(var.orchestration.hub.image, "ziplineai/hub-gcp")
  eval_image          = try(var.orchestration.eval.image, "ziplineai/eval-gcp")
  hub_verticle_class  = "ai.chronon.hub.GCPOrchestrationVerticle,ai.chronon.hub.GCPWorkflowExecutionVerticle,ai.chronon.hub.cleanup.GCPCleanupVerticle"
  spark_event_log_dir = try(var.orchestration.compute.spark_event_log_dir, "") != "" ? var.orchestration.compute.spark_event_log_dir : "gs://${local.cloud_args.warehouse_bucket}/spark-events"

  # Flink jar base path (§3.4, §9.4). Mandatory; empty =>
  # resolvedAdditionalJarUris drops bare filenames and Flink runs with no jars.
  # `zipline admin install` publishes the Spark 4 helper jars under the artifact
  # prefix; stacks that name a spark_libs_bucket keep reading their hand-uploaded copy.
  flink_jars_base_path = try(coalesce(
    try(local.cloud_args.flink_jars_base_path, ""),
    local.cloud_args.spark_libs_bucket != "" ? "gs://${local.spark_libs_bucket_name}/spark-4.1.3/libs/" : "${trimsuffix(local.deployment.artifact_prefix, "/")}/spark-4.1.3/libs/",
  ), "")

  polaris_base_location      = "gs://${local.cloud_args.warehouse_bucket}/polaris/polaris_${local.name_prefix}/"
  polaris_client_secret_name = "polaris-client-credentials"
  polaris_client_secret_key  = "OC_CREDENTIAL"
  # A ref, not the value: the Hub forwards it to jobs whose conf uses {OC_CREDENTIAL}, and jobs and
  # eval resolve it themselves. With the value on the Hub, it would be filled into job specs.
  polaris_credential_env = {
    name  = "OC_CREDENTIAL_VAULT_URI"
    value = google_secret_manager_secret.polaris_engine_credential.id
  }

  hub_metrics_reader = try(var.orchestration.hub.chronon_metrics_reader, try(var.orchestration.hub.metricsReader, "prometheus"))
  hub_metrics_port   = try(var.orchestration.hub.metrics_port, try(var.orchestration.hub.metricsPort, 8905))
  hub_prometheus_pod_annotations = local.hub_metrics_reader == "prometheus" ? {
    "prometheus.io/scrape" = "true"
    "prometheus.io/port"   = tostring(local.hub_metrics_port)
    "prometheus.io/path"   = "/metrics"
  } : {}

  module_orchestration = merge(var.orchestration, {
    # On by default here (not in the module) because this root always supplies
    # the StarRocks storage config that Data Explorer needs.
    data_explorer = { enabled = try(var.orchestration.data_explorer.enabled, true) }
    # On by default: dynamic profiles and online fetches are served by the fetcher.
    deployment           = merge(local.deployment, { deploy_fetcher = local.deploy_fetcher })
    extra_secret_objects = []
    secrets = merge(try(var.orchestration.secrets, {}), {
      extra_secret_objects = []
    })
  })

  # Preserve the GCP identity annotation even when custom ESO values replace
  # the wrapper defaults. The store uses a fixed account independently of the
  # account selected for the operator Deployment.
  eso_values          = merge({}, try(var.orchestration.addons.external_secrets_operator_values, {}))
  eso_service_account = merge({}, try(local.eso_values.serviceAccount, {}))
  # Match the external-secrets chart helpers for the fixed release name.
  eso_chart_name = coalesce(try(local.eso_values.nameOverride, null), "external-secrets")
  eso_fullname = trimsuffix(substr(coalesce(
    try(local.eso_values.fullnameOverride, null),
    strcontains("external-secrets", local.eso_chart_name) ? "external-secrets" : "external-secrets-${local.eso_chart_name}",
  ), 0, 63), "-")
  eso_service_account_name = coalesce(
    try(local.eso_service_account.name, null),
    coalesce(try(local.eso_service_account.create, null), true) ? local.eso_fullname : "default",
  )
  eso_store_service_account_name = "external-secrets"
  eso_install_managed            = coalesce(try(var.orchestration.addons.install_external_secrets_operator, null), true)
  eso_store_service_account_helm_owned = (
    local.eso_install_managed &&
    coalesce(try(local.eso_service_account.create, null), true) &&
    local.eso_service_account_name == local.eso_store_service_account_name
  )
  # Do not claim an externally installed ESO's account without an explicit opt-in.
  eso_store_service_account_managed = (
    coalesce(try(local.cloud_args.create_secret_store_service_account, null), local.eso_install_managed) &&
    !local.eso_store_service_account_helm_owned
  )
  eso_identity_annotations = {
    "iam.gke.io/gcp-service-account" = google_service_account.external_secrets.email
  }
  eso_operator_values = merge(local.eso_values, {
    serviceAccount = merge(local.eso_service_account, {
      annotations = merge(
        try(local.eso_service_account.annotations, {}),
        local.eso_identity_annotations,
      )
    })
  })

  # GKE supplies metrics-server and restricts system priority classes outside
  # kube-system. Retain the existing override behavior for these addons.
  provider_addons = merge(
    try(var.orchestration.addons.install_metrics_server, null) == null ? { install_metrics_server = false } : {},
    { external_secrets_operator_values = local.eso_operator_values },
    try(var.orchestration.addons.kuberay_operator_values, null) == null ? {
      kuberay_operator_values = {
        priorityClassName = ""
      }
    } : {},
  )

  # §3.4 runtime contract. Hub pod env emitted via provider_hub_env.
  hub_env = concat(
    [
      { name = "GCP_PROJECT_ID", value = local.cloud_args.project_id },
      { name = "GCP_BIGTABLE_INSTANCE_ID", value = local.bigtable_instance_name },
      { name = "CRUCIBLE_FLINK_JARS_BASE_PATH", value = local.flink_jars_base_path },
      { name = "LOG_PROVIDER", value = "gcp" },
    ],
    trimspace(local.cloud_args.kv_bulk_uploader) == "" ? [] : [
      { name = "KV_BULK_UPLOADER", value = trimspace(local.cloud_args.kv_bulk_uploader) },
    ],
    # Pub/Sub streaming needs the connector on the Flink classpath; it ships in
    # engine-gcp and `zipline admin install` uploads it to release/latest.
    contains([for e in try(var.orchestration.hub.env, []) : e.name], "CRUCIBLE_FLINK_ADDITIONAL_JARS") ? [] : [
      { name = "CRUCIBLE_FLINK_ADDITIONAL_JARS", value = "${trimsuffix(local.deployment.artifact_prefix, "/")}/release/latest/jars/connectors_pubsub_spark4_deploy.jar" },
    ],
    [local.polaris_credential_env],
  )

  # Eval reads project-id so BigQuery SDK/jobs resolve the current project
  # without extra config.
  eval_env = [
    { name = "GCP_PROJECT_ID", value = local.cloud_args.project_id },
    local.polaris_credential_env,
  ]

  # UI knob (§11): the UI *queries* Managed Prometheus; the hub stays on
  # Prometheus-style metrics (§3.4). Do not set CHRONON_METRICS_READER=gcp.
  # No UI LOG_PROVIDER here: the chart's Loki default is the only store with the
  # crucible-spark log profile; with "gcp" the UI's Spark log query never matches.
  ui_env = [
    { name = "METRICS_PROVIDER", value = "gcp" },
  ]

  # Every service gets runtime_env, so GOOGLE_CLOUD_PROJECT is set here only.
  runtime_env = [
    { name = "GOOGLE_CLOUD_PROJECT", value = local.cloud_args.project_id },
  ]

  fetcher_env = [
    { name = "PROVIDER", value = "GCP" },
    { name = "GCP_PROJECT_ID", value = local.cloud_args.project_id },
    { name = "GCP_BIGTABLE_INSTANCE_ID", value = local.bigtable_instance_name },
    { name = "CHRONON_METRICS_READER", value = "prometheus" },
    { name = "KV_STORE_TYPE", value = "bigtable" },
  ]

  provider_context = {
    addons = local.provider_addons
    database = {
      host = google_sql_database_instance.zipline.private_ip_address
      port = 5432
      name = local.cloud_args.database_name
    }
    prometheus = {
      # Managed Prometheus query endpoint used by the UI
      # (frontend/src/lib/server/metricsProvider.ts querying
      # monitoring.googleapis.com). Project-scoped, so the location is
      # `global` by convention.
      query_endpoint = "https://monitoring.googleapis.com/v1/projects/${local.cloud_args.project_id}/location/global/prometheus"
    }
    metrics_provider = "gcp"
    hub = {
      image          = local.hub_image
      verticle_class = local.hub_verticle_class
      pod_annotations = merge(
        local.hub_prometheus_pod_annotations,
        try(var.orchestration.hub.podAnnotations, {}),
        try(var.orchestration.hub.pod_annotations, {}),
      )
    }
    eval = {
      image = local.eval_image
    }
    compute = {
      object_store = {
        bucket = local.cloud_args.warehouse_bucket
        region = local.cloud_args.region
      }
      spark_event_log_dir = local.spark_event_log_dir
      # Spark on GCP uses Workload Identity + ADC + the Spark image's bundled
      # GoogleHadoopFileSystem — no fs.gs.auth.* keys, no key files.
      history_server_options = []
      service_account = {
        annotations = {
          "iam.gke.io/gcp-service-account" = google_service_account.spark.email
        }
      }
      flink_defaults = {
        serviceAccountAnnotations = {
          "iam.gke.io/gcp-service-account" = google_service_account.flink.email
        }
      }
    }
    service_account_annotations = {
      "iam.gke.io/gcp-service-account" = google_service_account.orchestration.email
    }
    secrets = {
      secret_store_service_account = {
        create      = local.eso_store_service_account_managed
        name        = local.eso_store_service_account_name
        annotations = local.eso_identity_annotations
      }
      secret_store = {
        create = true
        name   = "zipline-secret-store"
        kind   = "ClusterSecretStore"
        spec = {
          provider = {
            gcpsm = {
              projectID = local.cloud_args.project_id
              auth = {
                workloadIdentity = {
                  clusterLocation  = local.cloud_args.region
                  clusterName      = local.cluster_name
                  clusterProjectID = local.cloud_args.project_id
                  serviceAccountRef = {
                    name      = local.eso_store_service_account_name
                    namespace = local.orchestration_namespace
                  }
                }
              }
            }
          }
        }
      }
      database_remote_refs = {
        username = {
          key      = google_secret_manager_secret.db_credentials.secret_id
          property = "username"
        }
        password = {
          key      = google_secret_manager_secret.db_credentials.secret_id
          property = "password"
        }
      }
      auth_remote_refs = {
        for key in local.auth_secret_keys : key => {
          key      = local.auth_secret_id
          property = key
        }
      }
      extra_external_secrets = try(local.cloud_args.extra_external_secrets, [])
    }
    runtime_env = local.runtime_env
    hub_env     = local.hub_env
    eval_env    = local.eval_env
    ui_env      = local.ui_env
    fetcher_env = local.fetcher_env
    values      = local.provider_values
  }

  provider_values = {
    starrocks = {
      persistence = {
        storageClass = local.cloud_args.storage_class
      }
      # FE and CN use the orchestration KSA. GKE's metadata server supplies
      # its bound GSA credentials through the Compute Engine credential API.
      feConfig = {
        run_mode                                   = "shared_data"
        cloud_native_storage_type                  = "GS"
        gcp_gcs_path                               = "${local.cloud_args.warehouse_bucket}/dataexplorer"
        gcp_gcs_use_compute_engine_service_account = true
        enable_load_volume_from_conf               = true
      }
      awsGlueCatalog = {
        enabled = false
      }
      serviceAccount = local.orchestration_service_account
      nodeSelector   = local.system_node_selector
      tolerations    = local.system_node_tolerations
    }

    polaris = {
      nodeSelector = local.system_node_selector
      tolerations  = local.system_node_tolerations
      bootstrap = {
        runtimeClient = {
          credentialsSecret = {
            name = local.polaris_client_secret_name
            key  = local.polaris_client_secret_key
          }
          pushToSecretStore = {
            remoteKey = google_secret_manager_secret.polaris_engine_credential.secret_id
            metadata  = local.polaris_engine_credential_push_metadata
          }
        }
        rbac = {
          catalog = {
            # The chart derives a bucket-relative path from compute.objectStore
            # (bare name). Override to a scheme-prefixed URI so GCS catalogs
            # resolve. Mirrors AWS override (aws/.../locals.tf:484,589).
            defaultBaseLocation = local.polaris_base_location
            storage = {
              type             = "GCS"
              allowedLocations = [local.polaris_base_location]
              config = {
                gcsServiceAccount = google_service_account.polaris_storage.email
              }
            }
          }
        }
      }
    }

    compute = {
      historyServer = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
        persistence = {
          storageClass = local.cloud_args.storage_class
        }
      }
      loki = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
        storage = {
          storageClass = local.cloud_args.storage_class
        }
      }
      imagePrepull = {
        nodeSelector = local.image_prepull_node_selector
        tolerations  = local.image_prepull_node_tolerations
      }
      warmPool = local.compute_warm_pool
    }

    orchestration = {
      hub = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
      }
      ui = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
      }
      fetcher = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
      }
      eval = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
      }
    }

    costExport = {
      enabled      = local.cost_tracking_enabled
      cloud        = "gcp"
      namespace    = try(local.cost_tracking.namespace, try(var.orchestration.compute.default_namespace, "zipline-default"))
      schedule     = try(local.cost_tracking.schedule, "0 6 * * *")
      lookbackDays = try(local.cost_tracking.lookback_days, 5)
      gcp = {
        billingExportDataset = local.cost_billing_export_dataset
        projects             = try(local.cost_tracking.projects, [local.cloud_args.project_id])
        jobProject           = local.cloud_args.project_id
      }
      nodeSelector = { "zipline.ai/engine" = "spark", "zipline.ai/role" = "driver" }
      tolerations = [
        { key = "zipline.ai/workload", operator = "Equal", value = "spark", effect = "NoSchedule" },
        { key = "kubernetes.io/arch", operator = "Exists", effect = "NoSchedule" },
      ]
    }

    nodepoolExporter = {
      enabled      = true
      clusterName  = local.cluster_name
      nodeSelector = local.system_node_selector
      tolerations  = local.system_node_tolerations
    }

    "ingress-nginx-ui" = {
      controller = {
        nodeSelector = merge({ "kubernetes.io/os" = "linux" }, local.system_node_selector)
        tolerations  = local.system_node_tolerations
        service      = local.ingress_lb_service
        admissionWebhooks = {
          patch = {
            nodeSelector = merge({ "kubernetes.io/os" = "linux" }, local.system_node_selector)
            tolerations  = local.system_node_tolerations
          }
        }
      }
    }

    "spark-operator" = {
      hook = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
      }
      controller = {
        nodeSelector = local.system_node_selector
        tolerations  = local.system_node_tolerations
      }
    }
  }
}
