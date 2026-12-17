# AWS Zipline Orchestration

Creates the AWS cloud primitives for Zipline orchestration, installs the shared
`charts/zipline-orchestration` chart on EKS, and wires AWS infrastructure into
cloud-neutral chart values.

This wrapper owns AWS resources such as EKS, Karpenter, RDS Postgres, Secrets
Manager, S3 buckets, IAM roles, DynamoDB tables, Glue, AWS Managed Prometheus,
and the AWS load balancer integrations for ingress-nginx. The shared
`modules/zipline-orchestration` module owns the common Helm values and chart
installation behavior.

Set up the hostname in your DNS provider after apply. See [Configure ingress
DNS](#configure-ingress-dns) for the record type and target.

## Configuration Files

Supply environment-specific values through local, git-ignored Terraform variable
files. The root accepts two top-level objects:

- `orchestration`: shared Zipline installation settings.
- `aws`: AWS-specific infrastructure settings.

A minimal starting point looks like this:

```hcl
orchestration = {
  deployment = {
    customer_name   = "example"
    artifact_prefix = "s3://example-artifacts"
    zipline_version = "example-version"
  }

  ingress = {
    domain = "zipline.example.com"
  }
}

aws = {
  region              = "us-west-2"
  vpc_id              = "vpc-..."
  primary_subnet_id   = "subnet-..."
  secondary_subnet_id = "subnet-..."
}
```

Run with a backend configured for the target environment:

```shell
../../pull_crucible_config.sh aws
tofu init -reconfigure -backend-config=backend.hcl
```

If you use the OpenTofu 1.11 series, use 1.11.4 or later. Earlier 1.11
releases can fail when a fresh apply creates EKS and the Kubernetes provider
learns the cluster endpoint during apply. One symptom is an inconsistent
final plan for `kubernetes_storage_class_v1.gp3`. If an apply already failed,
upgrade OpenTofu and generate a fresh plan against the same state before
applying again. [OpenTofu 1.11.4 release notes](https://github.com/opentofu/opentofu/releases/tag/v1.11.4)

For the public demo, use the same wrapper with a separate git-ignored config:

```shell
cp public-demo.auto.tfvars.example public-demo.auto.tfvars
../../push_public_demo_config.sh
```

The public demo should keep datasource buckets in
`../public-demo-datasources` and reset only this orchestration layer weekly.

## Required Inputs

Set these for every environment.

| Field | Why it is required |
| --- | --- |
| `orchestration.deployment.customer_name` | Used as the environment/customer prefix for generated resources. |
| `orchestration.deployment.artifact_prefix` | S3 URI for Zipline artifacts. Defaults to `s3://zipline-<customer_name>-artifacts`. The wrapper creates the bucket portion of this URI. |
| `orchestration.deployment.zipline_version` | Base image tag. Hub and Eval use its Spark 4 variant; `nightly` stays `nightly` and other tags gain `-spark4`. |
| `orchestration.ingress.domain` | Public host used by the UI, Hub, Eval, and supporting ingress routes. |
| `aws.region` | AWS region for all regional resources and providers. |
| `aws.vpc_id` | VPC for EKS and RDS. |
| `aws.primary_subnet_id` | First subnet for EKS, RDS, AWS Managed Prometheus scraping, and load balancer placement. |
| `aws.secondary_subnet_id` | Second subnet for EKS, RDS, AWS Managed Prometheus scraping, and load balancer placement. |

The two subnets should be suitable for the cluster and database placement in the
target VPC. The ingress-nginx NLB is annotated to use these same subnets.

## Optional Inputs

Most optional fields have production-oriented defaults. Add them only when the
environment needs behavior different from the default.

### Installation

Use these when the Helm release or Kubernetes namespace needs a non-default
shape.

| Field | Default | Use when |
| --- | --- | --- |
| `orchestration.install.release_name` | `zipline-orchestration` | You need a different Helm release name. |
| `orchestration.install.namespace` | `zipline-system` | You install Zipline into a different namespace. |
| `orchestration.install.create_namespace` | `true` | The namespace is created outside Terraform. |
| `orchestration.install.namespace_labels` | `{"pod-security.kubernetes.io/enforce" = "restricted"}`, or `"baseline"` when `conf_repo.url` is set (merged under yours) | The namespace needs labels such as admission or ownership metadata. |
| `orchestration.install.namespace_annotations` | `{}` | The namespace needs annotations. |
| `orchestration.install.helm_wait` | `true` | You want to disable Helm waiting during iterative development. |
| `orchestration.install.helm_timeout` | `300` | The release needs more or less time to become ready. |
| `orchestration.install.atomic` | `false` | You want Helm to roll back failed upgrades automatically. |
| `orchestration.install.cleanup_on_fail` | `false` | You want Helm to delete newly-created resources after a failed upgrade. |
| `orchestration.install.dependency_update` | `false` | You want Helm to update chart dependencies during install. |

### Images and Pull Secrets

Crucible always runs Spark 4. Spark jobs and the History Server use
`ziplineai/spark:nightly`, Flink uses `ziplineai/flink:1.20.3-spark4`, and Hub
and Eval use the Spark 4 variant of `orchestration.deployment.zipline_version`.
Configure a pull secret when the environment needs authenticated Docker Hub
pulls.

| Field | Default | Use when |
| --- | --- | --- |
| `orchestration.image_pull_secret.name` | `docker-hub-creds` | A Kubernetes image pull Secret already exists, or you want a custom generated Secret name. |
| `orchestration.image_pull_secret.create` | `false` | Terraform should create the Docker Hub pull Secret. |
| `orchestration.image_pull_secret.dockerhub_username` | `ziplineai` | The pull token belongs to a different Docker Hub user. |
| `orchestration.image_pull_secret.dockerhub_token` | `""` | Required when `create = true`. |

### Container images

Chart sources and versions come from [`images.json`](../../images.json). To
pull every chart and image from a private registry, see
[Pull from a private registry](../../modules/zipline-orchestration/README.md#pull-from-a-private-registry).
On AWS this also covers Karpenter, the AWS Load Balancer Controller, Fluent Bit,
Hub, Eval, and the Flink jar download image. For an ECR registry, Terraform
gets Helm credentials itself and nodes pull with their ECR read-only policy.
The registry must be in `aws.region`.

Override workload and helper images in your `.tfvars` file using the
[shared image settings](../../modules/zipline-orchestration/README.md#override-workload-images).

### Ingress and TLS

To bring your own controller and routes, see the
[client-managed ingress setup](../../modules/zipline-orchestration/README.md#use-a-client-managed-ingress-controller).

By default, the wrapper creates an internet-facing NLB for ingress-nginx and the
shared chart creates Kubernetes Ingress resources for `orchestration.ingress.domain`.
TLS termination is expected to happen at ingress-nginx through Kubernetes TLS
Secrets.

| Field | Default | Use when |
| --- | --- | --- |
| `orchestration.ingress.class_name` | `nginx-ui` | You use a different ingress class. |
| `orchestration.ingress.tls_secret_name` | `""` | A Kubernetes TLS Secret should be attached to app ingresses. |
| `orchestration.ingress.cert_manager_cluster_issuer` | `""` | cert-manager should issue TLS certificates for the app ingresses. |
| `orchestration.ingress.create_cluster_issuer` | `false` | The chart should create a cert-manager ClusterIssuer. |
| `orchestration.ingress.cluster_issuer_email` | `""` | Required by ACME when creating a ClusterIssuer. |
| `orchestration.ingress.cluster_issuer_server` | Let's Encrypt production | You need staging ACME or another ACME server. |
| `orchestration.ingress.cluster_issuer_secret_name` | `""` | You want a specific ACME account private-key Secret name. |
| `orchestration.ingress.cluster_issuer_ingress_class` | ingress class name | The HTTP-01 solver should use a different ingress class. |
| `orchestration.ingress.annotations` | `{}` | App ingresses need extra annotations. |

ACM-specific load balancer TLS termination is not the default shared path. If an
environment needs it, layer the required ingress-nginx service annotations
through Helm values.

#### Configure ingress DNS

1. Set `orchestration.ingress.domain` to the hostname clients will use, such as
   `zipline.example.com`. After applying, read the Network Load Balancer
   hostname from the same OpenTofu state:

   ```shell
   tofu output -raw ingress_load_balancer_target
   ```

   If the output is empty, connect kubectl to the EKS cluster using the command
   printed by `tofu output -raw kubeconfig_command`. Wait for the ingress-nginx
   controller Service to show an external hostname in
   `kubectl get services -n zipline-system`, then run
   `tofu apply -refresh-only` and read the output again.

2. In the authoritative DNS zone for your hostname, create a record pointing to
   that load balancer:
   - In Route 53, create an **A alias**, select **Alias to Network Load
     Balancer**, and choose the NLB matching the output in the deployment
     region. An alias also works at the zone apex.
   - For a subdomain at another DNS provider, create a **CNAME** from
     `zipline.example.com` to the hostname in the output. If the provider asks
     for a relative name in the `example.com` zone, enter `zipline`. At the
     zone apex, use the provider's load-balancer alias or CNAME flattening
     feature if supported.

   Use the NLB hostname as the target so DNS follows changes to its addresses.
   [AWS Network Load Balancer DNS guidance](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/network-load-balancers.html)

3. Run `dig +short zipline.example.com A` and confirm it resolves to the NLB's
   addresses. Once the certificate is ready, run
   `curl --fail --show-error https://zipline.example.com/` to verify HTTPS.

#### Use a client-managed TLS certificate

Configure your certificate management system to create and renew a Secret of
type `kubernetes.io/tls` in the Zipline installation namespace
(`orchestration.install.namespace`, which defaults to `zipline-system`). The
Secret must contain `tls.crt` and `tls.key`. The certificate must cover your
ingress hostname.

Merge these settings into your existing `orchestration` input:

```hcl
addons = {
  install_cert_manager = false
}

ingress = {
  domain                      = "zipline.customer.example"
  tls_secret_name             = "customer-zipline-tls"
  cert_manager_cluster_issuer = ""
  create_cluster_issuer       = false
}
```

Use your DNS hostname and Secret name. Remove any cert-manager issuer
annotations you previously set in `orchestration.ingress.annotations`.

For an existing deployment, first inventory the Certificates, Ingresses, and
workloads across the cluster that rely on a Zipline-created ClusterIssuer.
Before changing the Zipline ingress, migrate every other dependent to an
independently managed issuer or certificate source and verify that issuance
and renewal still work. Helm removes the Zipline-created issuer when
`create_cluster_issuer` becomes `false`.

Create the client-managed Secret under a new name that no cert-manager
Certificate in the Zipline namespace references. After migrating the other
dependents, set `tls_secret_name` to the new name and apply the ingress changes
above, including `create_cluster_issuer = false`. Keep the bundled cert-manager
enabled during this apply and verify that HTTPS serves the client-managed
certificate.

Before applying the change to disable cert-manager, review the Terraform plan
for removal of its Helm release. If you enabled the optional OpenTelemetry
Operator, verify how its webhook certificate is provisioned before removing
cert-manager.

**Before disabling the bundled release**, inventory cert-manager resources
across the cluster:

```sh
kubectl get issuers,clusterissuers,certificates,certificaterequests,orders,challenges --all-namespaces
```

The bundled cert-manager chart defaults to `v1.13.3` with `installCRDs = true`.
Uninstalling that release can delete its custom resource definitions (CRDs)
and their custom resources across the cluster, including resources used by
other workloads. Terraform may show only the Helm release removal. Back up the
resources you need and verify that they are preserved or migrated before
setting `install_cert_manager = false`.
[cert-manager v1.13 Helm uninstall guidance](https://cert-manager.io/v1.13-docs/installation/helm/#uninstalling)

#### Use an existing cert-manager ClusterIssuer

If you already run cert-manager in the cluster, you can let it issue and renew
the certificate. Set `cert_manager_cluster_issuer` to the existing issuer's
name and set `tls_secret_name` to the Secret cert-manager should populate.

Before setting `install_cert_manager = false` on an existing deployment,
preserve or migrate the cert-manager CRDs and their resources. If the bundled
Helm release owns the CRDs, complete that transition before uninstalling it.
Verify that the selected ClusterIssuer and its Certificates will remain
available to a working cert-manager controller after the bundled release is
removed. Set `create_cluster_issuer = false` only after handling any
Zipline-created issuer as described below.

If Zipline originally created the ClusterIssuer, Helm removes it when you set
`create_cluster_issuer = false`. Before applying that change, complete an
ownership handoff that preserves the issuer outside the Zipline Helm release,
or create an independently managed ClusterIssuer under a different name.
For a replacement, verify that it is Ready and migrate any other dependents
of the original issuer first. Then set `cert_manager_cluster_issuer` to the
replacement name and `create_cluster_issuer = false` in the same Terraform
apply. Changing the name while creation is enabled makes the chart try to
create a ClusterIssuer with the replacement's name.

Cert-manager creates and renews the Secret in this mode. Use a Secret name
reserved for cert-manager so each TLS Secret has a single writer. When switching
from a client-managed certificate, choose a different Secret name for the
issuer-managed certificate.

### Authentication

Authentication is disabled unless `orchestration.auth.enabled = true`. When auth
is enabled, the AWS wrapper must be able to provide the auth secret values from
Secrets Manager.

Choose one of these secret sources:

| Field | Use when |
| --- | --- |
| `aws.auth_secret_arn` | Auth secrets already exist in AWS Secrets Manager. |
| `orchestration.auth.secrets_arn` | You want to use the shared auth secret ARN field instead of the AWS-specific alias. |

The expected auth secret properties are:

- `auth-secret`
- `google-oauth-client-secret`
- `github-oauth-client-secret`
- `microsoft-entra-oauth-client-secret`
- `sso-client-secret`
- `sso-saml-cert`, only when `orchestration.auth.sso_use_saml = true`

Populate the secret in Secrets Manager outside Terraform, then reference its ARN
in tfvars (alongside the other required AWS settings):

```hcl
aws = {
  auth_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:zipline-auth-AbCdEf"
}
```

`aws.auth_secret_values` is rejected, including empty maps. For existing installs,
set the ARN of the previously created auth secret and remove `auth_secret_values`
from tfvars before applying. Terraform relinquishes management of the existing
auth secret and its version without deleting them. Historical Terraform state
may still contain the old values.

`orchestration.image_pull_secret.dockerhub_token` remains supported. Arbitrary
Helm overrides remain unrestricted. Generated database credentials are unchanged.

Set only the auth provider fields that the environment uses:

| Field | Use when |
| --- | --- |
| `orchestration.auth.url` | The auth callback/public URL differs from the UI origin default. |
| `orchestration.auth.google_oauth_client_id` | Google OAuth is enabled. |
| `orchestration.auth.github_oauth_client_id` | GitHub OAuth is enabled. |
| `orchestration.auth.microsoft_entra_tenant_id` | Microsoft Entra auth is enabled. |
| `orchestration.auth.microsoft_entra_oauth_client_id` | Microsoft Entra auth is enabled. |
| `orchestration.auth.sso_provider_id` | SSO provider metadata is required by Zipline. |
| `orchestration.auth.sso_domain` | SSO provider metadata is required by Zipline. |
| `orchestration.auth.sso_issuer` | OIDC SSO is enabled. |
| `orchestration.auth.sso_client_id` | OIDC SSO is enabled. |
| `orchestration.auth.sso_use_saml` | SAML SSO is enabled instead of OIDC. |
| `orchestration.auth.sso_saml_entry_point` | SAML SSO is enabled. |
| `orchestration.auth.sso_saml_issuer` | SAML SSO is enabled. |
| `orchestration.auth.sso_saml_callback_url` | SAML SSO needs an explicit callback URL. |
| `orchestration.auth.idp_role_mapping` | IdP roles or groups need to map to Zipline roles. |
| `orchestration.auth.idp_group_claim` | The IdP uses a custom group claim. |

### Compute Namespaces

The default compute namespace is `zipline-default` for team `default`. Change
these values when an environment needs more than one compute namespace or custom
namespace policy.

| Field | Default | Use when |
| --- | --- | --- |
| `orchestration.compute.default_namespace` | `zipline-default` | Jobs should default to another namespace. |
| `orchestration.compute.namespaces` | `[{ name = "zipline-default", team = "default" }]` | You need multiple compute namespaces or team labels. |
| `orchestration.compute.namespace_defaults` | `labels` include `pod-security.kubernetes.io/enforce = "restricted"` (merged under yours) | Compute namespaces need default labels, annotations, ResourceQuota, or LimitRange settings. |
| `orchestration.compute.pod_security` | `{}` | Job pods need other UIDs or security contexts, or need them without the `enforce: restricted` label. |
| `orchestration.compute.job_secrets` | `[]` | Jobs should read secrets from Kubernetes Secrets in their namespace. Each listed Secret is mounted whole at `/mnt/secrets/<name>` on Spark and Flink pods; point a placeholder at a key with `<NAME>_VAULT_URI = "file:///mnt/secrets/<name>/<key>"`. |
| `orchestration.compute.spark_service_account` | `spark-operator-spark` | Spark jobs use a non-default service account name. |
| `orchestration.compute.flink_service_account` | `flink` | Flink jobs use a non-default service account name. |
| `orchestration.compute.rbac_create` | `true` | RBAC is managed outside this chart. |
| `orchestration.compute.hub_manages_namespaces` | `true` | Team namespaces must be created up front in `orchestration.compute.namespaces`, and the Hub must not create namespaces or RoleBindings. |
| `orchestration.compute.image_prepull_enabled` | `true` | You want to disable image prepull. |
| `orchestration.compute.image_prepull_images` | Spark 4 image | You want to prepull additional images alongside the Spark 4 image. |
| `orchestration.compute.warm_pool` | disabled in shared defaults, enabled by AWS provider values | You need to tune pre-warmed Spark driver capacity. |
| `orchestration.compute.system_priority_class` | disabled | Compute support workloads need a PriorityClass. |

Do not set `orchestration.compute.object_store.bucket` to an S3 URI. The AWS
wrapper supplies the warehouse bucket and region from `aws.warehouse_bucket` and
`aws.region`.

### Karpenter and EKS Capacity

Karpenter is enabled by default. The wrapper creates a tainted `system` NodePool
for Zipline system services and three compute NodePools shared by all teams:

| NodePool | Engine / workload taint value | `zipline.ai/role` label |
| --- | --- | --- |
| `spark-driver` | `spark` | `driver` |
| `spark-executor` | `spark` | `executor` |
| `flink` | `flink` | Unset (shared by both roles) |

Compute nodes carry engine and workload labels and a
`zipline.ai/workload=<engine>:NoSchedule` taint. Spark drivers use the on-demand
driver pool, and executors use the Spot executor pool. The Flink pool uses
on-demand capacity for both JobManagers and TaskManagers.
Team and role labels stay on pods. Adding a team namespace does not add NodePools.
Namespace ResourceQuotas, including mode-scoped quotas, enforce team budgets.
The pool limits below cap capacity across all teams using each pool; they do
not reserve capacity for a team.

| Field | Default | Use when |
| --- | --- | --- |
| `aws.cluster_name` | `<customer_name>-eks` | You need a stable or pre-approved EKS cluster name. |
| `aws.eks_version` | `1.36` | The environment must pin a different Kubernetes version. |
| `aws.eks_instance_type` | `m8a.4xlarge` | The managed default node group needs a different instance type. |
| `aws.eks_min_size` | `3` | The default node group minimum should change. |
| `aws.eks_desired_size` | `3` | The default node group desired size should change. |
| `aws.eks_max_size` | `8` | The default node group maximum should change. |
| `aws.eks_disk_size` | `100` | EKS node root volumes need a different size in GB. |
| `aws.ingress_traffic_policy` | `Cluster` | Set `Local` when the ingress NLB should preserve client source IPs. |
| `aws.personnel_arns` | `[]` | Human or automation IAM principals need EKS cluster-admin access. |
| `aws.karpenter.enabled` | `true` | Karpenter should be disabled for an environment. |
| `aws.karpenter.namespace` | `kube-system` | Karpenter should run in a different namespace. |
| `aws.karpenter.release_name` | `karpenter` | The Karpenter Helm release needs a different name. |
| `aws.karpenter.enable_zonal_shift` | `false` | You want Karpenter zonal shift integration. |
| `aws.karpenter.values` | `{}` | The Karpenter controller Helm release needs extra values. |
| `aws.karpenter.ec2_node_class` | computed secure defaults | You need to override EC2NodeClass details such as AMI alias, selectors, tags, or user data. |
| `aws.karpenter.ec2_node_class.instance_store_policy` | `RAID0` | You need to override how Karpenter configures EC2 instance-store disks. |
| `aws.karpenter.node_pools` | generated pools | You need to override generated NodePools or add new ones. |

Common Karpenter sizing knobs:

| Field | Default | Use when |
| --- | --- | --- |
| `aws.karpenter.compute_arch` | `["arm64"]` | Compute nodes must use another architecture. |
| `aws.karpenter.compute_categories` | `["c", "m", "r"]` | Compute nodes need other EC2 instance families. |
| `aws.karpenter.compute_instance_types` | `[]` | Pin compute pools to explicit EC2 instance types instead of category/generation selectors. |
| `aws.karpenter.min_instance_generation` | `"6"` | Pools should allow older or require newer instance generations. |
| `aws.karpenter.pool_limits` | `{ cpu = "1000", memory = "4000Gi" }` | The system pool needs a different launch cap. |
| `aws.karpenter.compute_limits` | `{}` | Apply common CPU or memory overrides to each compute pool. |
| `aws.karpenter.spark_driver_limits` | `{ cpu = "100", memory = "400Gi" }` | Spark drivers need a different launch cap; overrides common limits. |
| `aws.karpenter.spark_executor_limits` | `{ cpu = "1000", memory = "4000Gi" }` | Spark executors need a different launch cap; overrides common limits. |
| `aws.karpenter.flink_limits` | `{ cpu = "1100", memory = "4400Gi" }` | Flink needs a different launch cap; overrides common limits. |
| `aws.karpenter.system_expire_after` | `Never` | System nodes should be periodically recycled. |
| `aws.karpenter.system_min_vcpus` | `4` | System nodes should be smaller or larger. Smaller nodes can run out of memory and drop Loki. |
| `aws.karpenter.compute_expire_after` | `720h` | Compute nodes should recycle more or less often. |
| `aws.karpenter.system_termination_grace_period` | `5m` | System nodes need a different drain grace period. |

The Spark executor pool requires EC2 instance types with local NVMe. Karpenter
combines all instance-store disks into RAID0 and exposes the result as standard
Kubernetes ephemeral storage, so Spark can use its default `emptyDir` local
directories without provider-specific mounts. Drivers and the on-demand warm
pool do not require NVMe; image prepull selects nodes supporting Spark executors.

CPU Ray jobs use the shared `ray-control` / `ray-worker` pools through the
Hub's `CRUCIBLE_RAY_{HEAD,WORKER,SUBMITTER}_NODE_SELECTOR` and
`CRUCIBLE_RAY_{HEAD,WORKER,SUBMITTER}_TOLERATIONS`.

#### Ray GPU execution profiles

GPU training jobs opt into a named profile with `ray.placement.profile=<name>`
(platform `contracts/training-v1`, "Profile placement interface"). Each profile
configured here creates, in its own Helm release:

- NodePool `<name>`: GPU workers (`zipline.ai/role=worker`), pinned instance types, AMD64.
- NodePool `<name>-control`: on-demand c/m/r AMD64 nodes for the Ray head and submitter (`zipline.ai/role=control`).

Both carry `zipline.ai/engine=ray`, `zipline.ai/execution-profile=<name>` and the
`zipline.ai/workload=ray-<name>:NoSchedule` taint, scale from zero, and remove
empty nodes after one minute. One NVIDIA device plugin DaemonSet runs on every
Karpenter NVIDIA node; the shared EC2NodeClass resolves the AL2023 NVIDIA AMI for
GPU instance types, which supplies the driver and container runtime.

| Field | Default | Use when |
| --- | --- | --- |
| `aws.karpenter.ray_gpu_profiles.<name>.instance_types` | required | GPU instance types the workers may use, in any order (e.g. `["g6e.xlarge", "g5.xlarge"]`). |
| `aws.karpenter.ray_gpu_profiles.<name>.max_gpus` | required | Hard cap on concurrent GPUs for the profile (NodePool `nvidia.com/gpu` limit). |
| `aws.karpenter.ray_gpu_profiles.<name>.capacity_type` | `on-demand` | Workers may use `spot`. The control pool is always on-demand. |
| `aws.karpenter.ray_gpu_profiles.<name>.expire_after` | `48h` | Backstop node lifetime for both pools; whole hours. Job deadlines are the primary bound. |
| `aws.karpenter.ray_gpu_profiles.<name>.worker_limits` / `control_limits` | GPU cap / `{ cpu = "32", memory = "128Gi" }` | Extra NodePool limits. |
| `aws.karpenter.ray_gpu_namespace_quotas` | `{}` | Map of namespace to maximum `requests.nvidia.com/gpu`. |

```json
"karpenter": {
  "ray_gpu_profiles": { "s6e11-l40s": { "instance_types": ["g6e.xlarge", "g5.xlarge"], "max_gpus": 5 } },
  "ray_gpu_namespace_quotas": { "zipline-default": 5 }
}
```

Enable the profile on the Hub with `CRUCIBLE_RAY_GPU_PROFILES=<name>`.

Run the placement and chart tests without cloud credentials:

```bash
# Terraform or OpenTofu and Helm must be on PATH; TERRAFORM can override the binary.
uv run --with PyYAML python -m unittest discover -s tests -v
```

### Storage, Logs, and IAM Grants

The wrapper creates the artifact bucket, warehouse bucket, and logs bucket. Other
bucket fields grant access to externally managed buckets and do not create those
buckets.

| Field | Default | Use when |
| --- | --- | --- |
| `aws.logs_bucket` | `zipline-logs-<customer_name>` | You need a specific logs bucket name. |
| `aws.warehouse_bucket` | `zipline-<customer_name>-warehouse` | You want a specific warehouse bucket name. The wrapper creates it either way. |
| `aws.shared_warehouse_bucket` | `""` | Orchestration services need read access to an existing shared warehouse bucket. |
| `aws.spark_libs_bucket` | `""` | Spark needs access to an existing bucket for shared libraries. |
| `aws.additional_data_buckets` | `[]` | Spark compute and orchestration read paths need access to more buckets. |
| `aws.additional_flink_s3_buckets` | `[]` | Flink compute needs access to more buckets. |
| `aws.additional_flink_readonly_s3_buckets` | `[]` | Flink compute needs read-only access to externally managed artifact buckets. |
| `aws.encryption_kms_key_arn` | `""` | RDS, Secrets Manager, DynamoDB, or Polaris storage policy should use a specific KMS key. |
| `aws.encryption_kms_key_arns` | `{}` | DynamoDB replica regions need region-specific KMS keys. |

### Database

The AWS wrapper creates RDS Postgres and supplies the shared chart database
connection values. Override these only when the default RDS shape is not right
for the environment.

| Field | Default | Use when |
| --- | --- | --- |
| `aws.database_name` | `execution_info` | Zipline should use a different database name. |
| `aws.database_username` | `locker_user` | Zipline should use a different database username. |
| `aws.database_instance_class` | `db.m7g.large` | RDS needs more or less capacity. Avoid burstable (t3/t4g) classes: Polaris and the hub share this instance, and CPU credits run out under sustained catalog load. |
| `aws.database_allocated_storage` | `20` | RDS needs a different initial storage size in GB. |
| `aws.database_multi_az` | `true` | You want to disable or explicitly set Multi-AZ. |
| `aws.database_publicly_accessible` | `false` | The RDS instance must be publicly accessible. |
| `aws.database_backup_retention_days` | `7` | Backups need a different retention period. |

### DynamoDB, Glue, MSK, and Observability

To use your own log collector and backend, see the
[client-managed Loki-compatible backend setup](../../modules/zipline-orchestration/README.md#use-a-client-managed-loki-compatible-backend).

To publish sampled fetch responses and their schemas to an existing MSK topic,
set `aws.fetcher_ooc.cluster_name` and `aws.fetcher_ooc.topic` in your deployment
tfvars. The fetcher must be enabled and able to reach the cluster’s IAM brokers.
The wrapper resolves the bootstrap addresses and grants the orchestration role
producer access for the selected topic.

The AWS fetcher uses the Terraform-managed DynamoDB tables. The wrapper passes
the table prefix, TTL setting, and replica regions to the fetcher automatically.

| Field | Default | Use when |
| --- | --- | --- |
| `aws.kv_table_prefix` | `""` | Hub needs a prefix for Chronon KV tables. |
| `aws.redis.enabled` | `false` | Use Redis for the Chronon KV store instead of DynamoDB. With no existing cluster nodes, Terraform creates a TLS-enabled ElastiCache Redis cluster. |
| `aws.redis.cluster_nodes` | `""` | Existing Redis seed nodes as comma-separated `host:port` values. Leave empty to create a managed cluster. For ElastiCache, use its cluster configuration endpoint. |
| `aws.redis.password_secret_arn` | `""` | Optional Secrets Manager ARN holding the existing Redis password as a JSON field. Managed clusters generate and store a password automatically. |
| `aws.redis.password_secret_key` | `"password"` | JSON field name containing the Redis password in Secrets Manager. |
| `aws.redis.use_ssl` | `true` | Use TLS for Redis connections. |
| `aws.redis.node_type` | `"cache.t4g.small"` | ElastiCache node type for a managed cluster. |
| `aws.redis.shards` | `1` | Number of shards in a managed Redis cluster. |
| `aws.redis.replicas_per_shard` | `1` | Replica count per shard in a managed cluster. Set to `0` for a single-node test cluster. |
| `aws.redis.auth` | `"password"` | `"iam"` signs in with ElastiCache IAM auth instead of a password. Existing clusters only. |
| `aws.redis.iam_user_id` | `""` | With IAM auth: the ElastiCache user ID (an IAM-authenticated user in the cache's user group). |
| `aws.redis.iam_cache_name` | `""` | With IAM auth: the replication group ID, or the serverless cache name. |
| `aws.redis.iam_serverless` | `false` | With IAM auth: `true` for a serverless cache. |
| `aws.kv_enable_ttl` | `true` | TTL should be disabled for KV records. |
| `aws.kv_replica_regions` | `[]` | DynamoDB global table replicas are required. |
| `aws.kv_batch_table_gc_age_days` | `""` | Override (in days) for the DynamoDB batch-table GC age used by the Hub's `AWSCleanupVerticle`. Empty falls back to the platform default of 30 days. Set to e.g. `"7"` to sweep batch upload tables more aggressively, or a larger value to retain them longer. No effect when `aws.kv_enable_ttl` is `false`. |
| `aws.kv_read_capacity` | `10` | Provisioned read capacity for the table-partitions table needs tuning. |
| `aws.kv_write_capacity` | `10` | Provisioned write capacity for the table-partitions table needs tuning. |
| `aws.glue_schema_registry_name` | `zipline-<customer_name>` | You want to use an existing Glue registry or a specific registry name. |
| `aws.msk_cluster_arn` | `""` | Flink needs IAM permissions for an MSK cluster. |
| `aws.amp_workspace_arn` | created workspace ARN | Scraping, UI queries, and IAM permissions should use an existing AWS Managed Prometheus workspace. |
| `aws.eks_log_group` | `/aws/eks/<cluster_name>/containers` | UI log links should point at a different EKS log group. |

To let Terraform create a managed cluster, set `aws.redis.enabled = true` and
leave `cluster_nodes` empty. To use a cluster managed elsewhere, provide its
seed endpoint and, when needed, a Secrets Manager secret ARN containing the
password JSON field:

```hcl
redis = {
  enabled       = true
  cluster_nodes = "clustercfg.example.abc123.usw2.cache.amazonaws.com:6379"
  password_secret_arn = "arn:aws:secretsmanager:us-west-2:123456789012:secret:existing-redis-auth-AbCdEf"
  password_secret_key = "password"
  use_ssl       = true
}
```

For an existing unauthenticated cluster, omit `password_secret_arn`. The
orchestration Hub and fetcher receive the Redis settings, and the Hub passes
them to submitted Spark and Flink jobs. When a password is configured, the
secret is synchronized into each configured compute namespace and Spark injects
it into driver and executor pods as `REDIS_PASSWORD`. Managed Redis creates a
cluster-mode enabled ElastiCache replication group and a generated credential
in Secrets Manager. When Redis is disabled, the existing DynamoDB configuration
remains active.

To sign in to an existing ElastiCache cluster with IAM instead of a password,
set `auth = "iam"` with the cache's IAM user and name:

```hcl
redis = {
  enabled        = true
  cluster_nodes  = "my-cache-abc123.serverless.usw2.cache.amazonaws.com:6379"
  use_ssl        = true
  auth           = "iam"
  iam_user_id    = "zipline"
  iam_cache_name = "my-cache"
  iam_serverless = true
}
```

Each Redis client then signs a 15-minute token with its own role: the Hub and
fetcher (orchestration role), and Spark and Flink, which get the settings
through `CRUCIBLE_SPARK_ADMIN_CONF` and `CRUCIBLE_FLINK_ADMIN_CONF`. Terraform
grants those three roles `elasticache:Connect` on the cache and the user, and
no password secret is created or read. IAM auth needs a Zipline release with
`REDIS_CREDENTIALS_PROVIDER` support; older releases ignore these settings. The
policy assumes the cache is in the deployment's AWS account and region. For a
cache elsewhere, grant `elasticache:Connect` yourself and use the env settings
described in `../zipline-orchestration-existing-eks/README.md`.

### Fetcher metrics

When `orchestration.deployment.deploy_fetcher` is enabled, the chart enables
Prometheus metrics by default. The AMP `fetcher` scrape job discovers the
`chronon-metrics` and `vertx-metrics` container ports (8905 and 8906) and scrapes
both `/metrics` endpoints. No pod scrape annotations or tfvars changes are
required for the default configuration.

Explicit metrics environment variables in `orchestration.fetcher_env` or
`orchestration.runtime_env` are preserved. For example, an existing `http`
reader continues to use its OTLP collector instead of the AMP fetcher job.
Chart settings can also be overridden through
`orchestration.values.orchestration.fetcher`; see the
[chart metrics configuration](../../charts/zipline-orchestration/README.md#fetcher-metrics).

Apply the wrapper to update both the Helm deployment and AMP scraper. After
the fetcher rollout, run fetch requests and query `up{job="fetcher"}` in the
configured AMP workspace. Each running fetcher pod should have two healthy
targets. Check `vertx_http_server_requests_total` for HTTP metrics and
`join_fetch_java_overall_latency_millis_bucket` for join latency metrics.

### Secrets

The wrapper configures External Secrets Operator against AWS Secrets Manager for
database and auth secrets. Add extra secrets when workloads need additional
Kubernetes Secrets sourced from AWS Secrets Manager.

| Field | Use when |
| --- | --- |
| `aws.extra_external_secrets` | You need additional `ExternalSecret` resources. |
| `aws.extra_secret_arns` | The External Secrets service account needs access to more Secrets Manager ARNs. |
| `orchestration.secrets.extra_external_secrets` | You want to define additional ExternalSecret resources through the shared interface. |
| `orchestration.secrets.secret_store` | You need to customize the generated SecretStore. |
| `orchestration.secrets.external_secrets_enabled` | External Secrets Operator is managed differently or disabled. |

Legacy SecretProviderClass inputs are no longer supported. Use External Secrets
fields instead.

### Addons

The shared module installs common Kubernetes addons by default.

| Field | Default | Use when |
| --- | --- | --- |
| `orchestration.addons.install_external_secrets_operator` | `true` | External Secrets Operator is installed elsewhere. |
| `orchestration.addons.install_cert_manager` | `true` | cert-manager is installed elsewhere or not needed. |
| `orchestration.addons.install_flink_operator` | `true` | Flink operator is installed elsewhere or not needed. |
| `orchestration.addons.install_opentelemetry_operator` | `false` | OpenTelemetry operator should be installed. |
| `orchestration.addons.external_secrets_operator_values` | `{}` | The External Secrets Operator Helm release needs custom values. |
| `orchestration.addons.cert_manager_values` | `{}` | The cert-manager Helm release needs custom values. |

### Runtime and Advanced Helm Overrides

Use these as escape hatches for environment-specific behavior that is not
covered by a typed input above.

| Field | Use when |
| --- | --- |
| `orchestration.runtime_env` | Environment variables should be added to all services. |
| `orchestration.hub_env` | Hub needs extra environment variables. |
| `orchestration.ui_env` | UI needs extra environment variables. |
| `orchestration.fetcher_env` | Fetcher needs extra environment variables, including metrics reader or port overrides. |
| `orchestration.eval_env` | Eval needs extra environment variables. |
| `orchestration.hub.pod_annotations` | Hub pods need additional annotations, such as scrape annotations. |
| `orchestration.hub.chronon_metrics_reader` | Hub metrics should use a reader other than the Prometheus default. |
| `orchestration.hub.metrics_port` | Hub Prometheus metrics should expose a different port. |
| `orchestration.hub.data_quality_metrics_dataset` | Hub should publish data-quality metrics to a specific dataset. |
| `orchestration.ui.origin` | The public UI origin differs from `https://<ingress.domain>`. |
| `orchestration.deployment.deploy_fetcher` | Defaults to `true`. Set `false` to skip the fetcher service, which serves online fetches and dynamic profile values. |
| `orchestration.values` | Raw Helm values should be merged before provider values. |
| `orchestration.extra_values` | Raw Helm values should be merged after typed and provider values. |
| `orchestration.extra_values_yaml` | Raw Helm values are easier to provide as YAML strings. |

Prefer typed inputs over raw Helm values. Use `extra_values` for intentional
one-off overrides that should remain local to an environment.

## Standby

`crucible-down.sh` scales every Deployment and StatefulSet outside `kube-system` to 0 and suspends CronJobs and
ScheduledSparkApplications, so Karpenter removes all of its nodes. The EKS control plane, the managed node group, RDS,
DynamoDB and S3 keep running. `crucible-up.sh` restores the saved replica counts and waits for the hub.

```bash
./crucible-down.sh [cluster-name] [region]   # defaults: crucible-eks us-west-2
./crucible-up.sh [cluster-name] [region]
```

On crucible (3 x `t3a.medium` node group, `db.t4g.medium` RDS) a down took about 6 minutes and an up had every pod
ready in under 3 minutes. A `tofu apply` that re-renders a helm release while in standby resets that release's replicas.

## Outputs

The most commonly used outputs are:

| Output | Use |
| --- | --- |
| `kubectl_config_command` | Configure `kubectl` for the created EKS cluster. |
| `artifact_bucket` | Confirm the artifact bucket created from `artifact_prefix`. |
| `warehouse_bucket` | Confirm the warehouse bucket. |
| `logs_bucket` | Confirm the logs bucket. |
| `ingress_load_balancer_target` | Create the external DNS record for `orchestration.ingress.domain`. |
| `orchestration_service_account_role_arn` | Inspect or integrate the orchestration IRSA role. |
| `spark_compute_role_arn` | Inspect or integrate the Spark compute IRSA role. |
| `flink_compute_role_arn` | Inspect or integrate the Flink compute IRSA role. |

## Notes

The shared Helm chart bootstraps Polaris runtime authentication. On each install
or upgrade, the Polaris bootstrap hook reconciles a non-root `chronon`
principal, grants it access to the seeded catalog role, writes its
`client_id:client_secret` value into the `polaris-client-credentials`
Kubernetes Secret as `OC_CREDENTIAL`, and restarts Hub so Spark catalog
placeholders can be resolved without customer-supplied Polaris credentials.

## Reading Iceberg from outside Crucible

A system outside the cluster — a customer's own training platform, say — reads
Zipline's Iceberg tables through the published catalog. Polaris already serves
it at `https://<orchestration.ingress.domain>/services/catalog`, so no network
work is involved; what the external system needs is a Polaris principal that
can only read.

**No AWS identity is required on the reader's side.** Polaris vends scoped,
temporary storage credentials from its own `*-polaris-storage` role, bounded by
`polaris.bootstrap.rbac.catalog.storage.allowedLocations`. The reader
authenticates to Polaris; Polaris authenticates to S3. Nothing in the reader's
environment needs permission on the warehouse bucket, which is also why the
check below only means something with `AWS_*` unset.

Declare each reader as a field on the `orchestration` object in the
environment's tfvars:

```hcl
orchestration = {
  # ...existing fields...
  polaris_external_readers = [{
    principal     = "coinbase-reader"
    catalogGrants = ["TABLE_READ_DATA", "TABLE_READ_PROPERTIES", "TABLE_LIST",
                     "NAMESPACE_READ_PROPERTIES", "NAMESPACE_LIST"]
  }]
}
```

`principalRole`, `catalogRole`, and `credentialsSecret` default to the
principal's name; `namespaces` narrows the grants. This is a named input rather
than a `polaris` block under `orchestration.values` because that path is a
shallow `merge()` — a tfvars `polaris` object would replace the one Terraform
builds and take the storage `roleArn` with it.

The bootstrap hook creates the principal, a principal role, and a catalog role
holding only those grants, then writes `client_id:client_secret` to the
`polaris-<principal>-credentials` Secret. Read it once and hand it over out of
band:

```bash
kubectl -n zipline-system get secret polaris-coinbase-reader-credentials \
  -o jsonpath='{.data.CREDENTIAL}' | base64 -d
```

Only read privileges are accepted — `helm template` and therefore
`terraform plan` fail on a write privilege, on reuse of the engine's catalog
role, on either engine principal role, or on the runtime client's own
principal. So a credential issued for reading cannot be used to write. Grants
are catalog-wide unless `namespaces` narrows them; a namespace listed there must
already exist, since readers do not create namespaces.

Grants are added and never revoked. Narrowing a reader's lists, or removing the
reader from the tfvars entirely, does not take access away: the existing grants
stay on the catalog role and the principal's credential keeps working. To
actually revoke, delete the principal (and its catalog role) in Polaris:

```bash
kubectl -n zipline-system port-forward svc/polaris-service 8181:8181   # separate shell
# with a root token from polaris-bootstrap-credentials:
curl -X DELETE "$POLARIS/api/management/v1/principals/coinbase-reader"
curl -X DELETE "$POLARIS/api/management/v1/catalogs/$CATALOG/catalog-roles/coinbase-reader"
```

Verify from a host outside the cluster, with no AWS credentials in the
environment:

```bash
env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN \
    -u AWS_PROFILE python3 - <<'PY'
from pyiceberg.catalog import load_catalog

catalog = load_catalog("polaris", **{
    "type": "rest",
    "uri": "https://<orchestration.ingress.domain>/services/catalog",
    "warehouse": "polaris_<customer_name>",
    "credential": "<client_id>:<client_secret>",
    "scope": "PRINCIPAL_ROLE:coinbase-reader",
    "header.X-Iceberg-Access-Delegation": "vended-credentials",
})
print(catalog.list_namespaces())
print(catalog.load_table("default.<table>").scan(limit=10).to_arrow())
PY
```

The reader is only correct if it also *fails* to do more than read. Both of
these must raise:

```python
catalog.create_table("default.probe", schema)          # TABLE_CREATE not granted
catalog.load_table("<other_team>.<table>")             # outside the granted scope
```

## Data Explorer

Data Explorer is enabled by default. To turn it off, add this field to the
existing `orchestration` object in the environment's tfvars:

```hcl
orchestration = {
  # Existing deployment and other settings...
  data_explorer = {
    enabled = false
  }
}
```

`enabled = false` disables the UI feature, StarRocks Helm release (operator and
cluster), and catalog initialization job.
This setting takes precedence over additional Helm values so the UI and
StarRocks deployment stay consistent. Polaris remains available for other services.

Existing deployments that omit `data_explorer` get StarRocks on their next
apply. Set `enabled = false` first to keep it off.

### Databricks credentials

When `aws.databricks_client_id` is set, provide both Secrets Manager ARNs:

```hcl
aws = {
  # Include the other required AWS settings.
  databricks_client_id         = "your-service-principal-client-id"
  databricks_client_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:databricks-client-AbCdEf"
  databricks_credential_arn    = "arn:aws:secretsmanager:us-east-1:123456789012:secret:databricks-credential-AbCdEf"
}
```

Manage both secret values outside Terraform. The first secret must contain the
raw client secret; the second must contain `client_id:client_secret` for the
Iceberg REST catalog. Neither value is a JSON object. Keep both secrets in sync
when rotating credentials. Terraform passes their ARNs to runtime configuration
and grants the Flink, Spark, and orchestration roles read access to those ARNs.
Ray training head, worker, and submitter pods use the configured Spark service
account (`spark-operator-spark` by default), so they assume the same
`<name_prefix>-spark-compute-execution` role and receive this policy, including
its customer-managed KMS decrypt permissions. There is no separate Ray IAM role
in this configuration.

To migrate, replace `aws.databricks_client_secret` with the ARNs of the two
existing secrets before applying. Terraform relinquishes management of both
secrets and their versions without deleting them. The old plaintext input is
rejected even when empty or Databricks is disabled. Historical Terraform state
may still contain the old values. Docker Hub token inputs are unchanged.

Databricks ARN inputs must include the six-character Secrets Manager suffix.
Terraform resolves both references with metadata-only `DescribeSecret` lookups
and checks that AWS returns exactly the supplied ARN. With these tfvars inputs,
missing, inaccessible, or partial references fail during planning. The Terraform
identity needs `secretsmanager:DescribeSecret` on both secrets; it does not need
`GetSecretValue` for these lookups. Lookups use the configured AWS provider region.
This checks metadata access and existence, not secret contents or the runtime
roles' `GetSecretValue`/KMS permissions.

For customer-managed encryption keys, Terraform reads `kms_key_id` from each
secret's metadata and resolves it to a key ARN with `DescribeKey`. It grants
`kms:Decrypt` to the Databricks runtime roles only for that key, through Secrets
Manager in the secret's region, with the corresponding secret ARN as encryption
context. AWS-managed keys receive no additional decrypt statement. There is no
KMS tfvars input. The Terraform identity needs `kms:DescribeKey` on explicitly
configured encryption keys; runtime roles do not need it to read secret values.

The externally managed key policy must also allow the runtime roles to decrypt
(or enable their IAM permissions). Terraform does not modify key policies. After
changing a secret's encryption key, apply Terraform to refresh these permissions.

## Cost tracking

Cost tracking turns on once `cost_tracking.cur_export_path` is set. A daily Spark job
(`ScheduledSparkApplication` `cost-export` in the default compute namespace) reads the CUR 2.0
export and writes `zipline_catalog.cost.daily_cost` in Polaris, one row per day, account, cluster,
namespace, service and usage type. Data Explorer can query it. GCP writes the same table from its
billing export.

Prerequisites, done once by the customer in the payer (management) account:

1. Billing and Cost Management → Cost Management preferences → **Split cost allocation data**:
   turn on Amazon EKS with **Resource requests**. Pod-level rows only cover usage after this.
2. Data Exports → create a **CUR 2.0** export with **Include split cost allocation data**, daily
   granularity, Parquet, overwrite mode.
3. Allow the cluster account to read the export bucket:

   ```json
   {
     "Sid": "ZiplineCostExportRead",
     "Effect": "Allow",
     "Principal": { "AWS": "arn:aws:iam::<cluster account>:root" },
     "Action": ["s3:ListBucket", "s3:GetBucketLocation", "s3:GetObject"],
     "Resource": ["arn:aws:s3:::<bucket>", "arn:aws:s3:::<bucket>/*"]
   }
   ```

```hcl
orchestration = {
  # Existing settings...
  cost_tracking = {
    cur_export_path = "s3://<bucket>/<prefix>/<export name>/data"
    # Optional:
    # enabled       = false                 # turn off while keeping the path
    # accounts      = ["<account id>"]      # default: the cluster account
    # schedule      = "0 6 * * *"
    # lookback_days = 5
  }
}
```

Terraform adds an inline policy (`<name_prefix>-spark-compute-cost-export`) to the Spark compute
role for read access to that path. Each run rewrites the last `lookback_days` days, because billing
rows keep arriving for a few days after usage.

How rows map: pod rows carry their pod's share of the node (`allocated`); each pod's share of
unused node capacity is a separate `idle` row; the node's own EC2 rows are dropped for days its pods
cover, and the part of the node cost no pod covered becomes an `unallocated` row, so totals still
match the bill. Team is derived from the namespace: `zipline-<team>` maps to `<team>`; other
namespaces, idle capacity and costs outside Kubernetes map to `shared`.

## Conf repository sandbox

Set `orchestration.conf_repo.url` to enable the internal sandbox and repository
editor configuration. See the [sandbox configuration guide](../../charts/zipline-orchestration/SANDBOX.md)
for inputs, cloud secret references, and image availability requirements.

## Sandbox network isolation

Sandbox networking uses an allowlisted egress proxy and NetworkPolicies.
See the [sandbox network guide](../../charts/zipline-orchestration/SANDBOX.md#sandbox-network-isolation)
for configuration, cluster enforcement, and rollout considerations.

## Agents UI configuration

Set `orchestration.agents.enable = true` to add `AGENTS=true` and
`AGENTS_LLM_PROXY_URL=http://orchestration-ui-service` to the UI container.
The URL points back to the UI as reached by the sandbox, using the UI Service's
port 80. Set `orchestration.agents.llm_proxy_url` to override that URL.
When `enable` is false or omitted, neither variable is added.
This configures the UI only; it does not provision agent runtime services.

### Agent provider API keys

Set `orchestration.agents.anthropic_api_key_remote_ref`,
`orchestration.agents.openai_api_key_remote_ref`, and/or
`orchestration.agents.gemini_api_key_remote_ref` to cloud secret references.
When agents are enabled, External Secrets syncs these into the UI through
`secretKeyRef` as `AGENTS_ANTHROPIC_API_KEY`, `AGENTS_OPENAI_API_KEY`, and
`AGENTS_GOOGLE_API_KEY`, respectively.
See [provider credential configuration](../../charts/zipline-orchestration/AGENT_CREDENTIALS.md)
for reference formats and examples. All references are optional.
