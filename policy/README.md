# Static OpenTofu checks

Run from the repository root with Conftest 0.62.0. Combine files within each
module so S3 access blocks can reference buckets in other files.

```sh
conftest verify &&
for dir in aws/* azure/* gcp/* modules/*; do
  conftest test --combine "$dir"/*.tf || exit 1
done
```

The rules check AWS security groups for public SSH, S3 public access blocks,
GCS public access prevention, Azure container access, and encryption settings
on RDS instances, EBS volumes and launch template EBS mappings.

Conftest reads HCL without credentials. It does not evaluate expressions,
expand dynamic blocks or inspect deployed permissions. SSH checks match literal
IPv4 and IPv6 default routes. S3 checks expect a direct reference to the
bucket's `id`. Encryption and public access controls must use literal settings.
