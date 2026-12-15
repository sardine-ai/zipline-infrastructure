data "aws_iam_policy_document" "orchestration_irsa_assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }
    actions = ["sts:AssumeRoleWithWebIdentity"]
    condition {
      test     = "StringEquals"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub"
      values   = ["system:serviceaccount:${local.orchestration_namespace}:${local.orchestration_service_account}"]
    }
    condition {
      test     = "StringEquals"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "orchestration_irsa" {
  name               = "${local.name_prefix}-orchestration-irsa"
  assume_role_policy = data.aws_iam_policy_document.orchestration_irsa_assume_role.json

  tags = {
    Name = "${local.name_prefix}-orchestration-irsa"
  }
}

data "aws_iam_policy_document" "orchestration_secrets_policy" {
  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetSecretValue",
    ]
    resources = compact(concat([
      aws_secretsmanager_secret.db_credentials.arn,
      local.auth_enabled ? local.auth_secret_arn : "",
    ], local.extra_external_secret_arns))
  }
}

resource "aws_iam_role_policy" "orchestration_secrets" {
  name   = "${local.name_prefix}-orchestration-secrets"
  role   = aws_iam_role.orchestration_irsa.id
  policy = data.aws_iam_policy_document.orchestration_secrets_policy.json
}

data "aws_iam_policy_document" "orchestration_s3_policy" {
  statement {
    effect = "Allow"
    actions = [
      "s3:DeleteObject",
      "s3:GetObject",
      "s3:ListBucket",
      "s3:PutObject",
    ]
    resources = [
      "arn:aws:s3:::${local.cloud_args.warehouse_bucket}",
      "arn:aws:s3:::${local.cloud_args.warehouse_bucket}/*",
    ]
  }

  dynamic "statement" {
    for_each = length(local.orchestration_s3_read_buckets) > 0 ? [1] : []
    content {
      effect = "Allow"
      actions = [
        "s3:GetObject",
        "s3:ListBucket",
      ]
      resources = flatten([
        for bucket in local.orchestration_s3_read_buckets : [
          "arn:aws:s3:::${bucket}",
          "arn:aws:s3:::${bucket}/*",
        ]
      ])
    }
  }
}

resource "aws_iam_role_policy" "orchestration_s3" {
  name   = "${local.name_prefix}-orchestration-s3"
  role   = aws_iam_role.orchestration_irsa.id
  policy = data.aws_iam_policy_document.orchestration_s3_policy.json
}

resource "aws_iam_role_policy" "orchestration_polaris_storage_assume_role" {
  name = "${local.name_prefix}-polaris-storage-assume-role"
  role = aws_iam_role.orchestration_irsa.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = aws_iam_role.polaris_storage.arn
        Condition = {
          StringEquals = {
            "sts:ExternalId" = local.polaris_storage_external_id
          }
        }
      }
    ]
  })
}

data "aws_iam_policy_document" "orchestration_dynamodb_policy" {
  statement {
    effect = "Allow"
    actions = [
      "dynamodb:BatchGetItem",
      "dynamodb:BatchWriteItem",
      "dynamodb:CreateTable",
      "dynamodb:DeleteItem",
      "dynamodb:DeleteTable",
      "dynamodb:DeleteTableReplica",
      "dynamodb:DescribeTable",
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:Query",
      "dynamodb:Scan",
      "dynamodb:UpdateItem",
      "dynamodb:UpdateTable",
      "dynamodb:UpdateTimeToLive",
    ]
    # Wildcard the region so replica-region ARNs (see KV_REPLICA_REGIONS) are
    # covered — DeleteTableReplica acts on the replica's ARN, not the primary's.
    resources = [
      "arn:aws:dynamodb:*:${data.aws_caller_identity.current.account_id}:table/*",
    ]
  }

  # ListTables is a service-level action and requires resource "*". Used by
  # AWSCleanupVerticle to enumerate stale batch KV tables for GC.
  statement {
    effect    = "Allow"
    actions   = ["dynamodb:ListTables"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "orchestration_dynamodb" {
  name   = "${local.name_prefix}-orchestration-dynamodb"
  role   = aws_iam_role.orchestration_irsa.id
  policy = data.aws_iam_policy_document.orchestration_dynamodb_policy.json
}

data "aws_iam_policy_document" "orchestration_cloudwatch_logs_policy" {
  statement {
    effect = "Allow"
    actions = [
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
      "logs:FilterLogEvents",
      "logs:GetLogEvents",
      "logs:GetQueryResults",
      "logs:StartQuery",
      "logs:StopQuery",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "orchestration_cloudwatch_logs" {
  name   = "${local.name_prefix}-orchestration-cloudwatch-logs"
  role   = aws_iam_role.orchestration_irsa.id
  policy = data.aws_iam_policy_document.orchestration_cloudwatch_logs_policy.json
}

data "aws_iam_policy_document" "orchestration_amp_policy" {
  statement {
    effect = "Allow"
    actions = [
      "aps:GetLabels",
      "aps:GetMetricMetadata",
      "aps:GetSeries",
      "aps:QueryMetrics",
    ]
    resources = [local.amp_workspace_arn]
  }
}

resource "aws_iam_role_policy" "orchestration_amp" {
  name   = "${local.name_prefix}-orchestration-amp"
  role   = aws_iam_role.orchestration_irsa.id
  policy = data.aws_iam_policy_document.orchestration_amp_policy.json
}

data "aws_iam_policy_document" "orchestration_glue_policy" {
  statement {
    effect = "Allow"
    actions = [
      "glue:GetDatabase",
      "glue:GetDatabases",
      "glue:GetPartition",
      "glue:GetPartitions",
      "glue:GetTable",
      "glue:GetTables",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "orchestration_glue" {
  name   = "${local.name_prefix}-orchestration-glue"
  role   = aws_iam_role.orchestration_irsa.id
  policy = data.aws_iam_policy_document.orchestration_glue_policy.json
}

data "aws_iam_policy_document" "bedrock_invoke_policy" {
  statement {
    effect = "Allow"
    actions = [
      "bedrock:InvokeModel",
      "bedrock:InvokeModelWithResponseStream",
    ]
    resources = [
      "arn:aws:bedrock:${data.aws_region.current.name}::foundation-model/*",
    ]
  }
}

resource "aws_iam_role_policy" "orchestration_bedrock" {
  name   = "${local.name_prefix}-orchestration-bedrock"
  role   = aws_iam_role.orchestration_irsa.id
  policy = data.aws_iam_policy_document.bedrock_invoke_policy.json
}

data "aws_iam_policy_document" "spark_compute_assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }
    actions = ["sts:AssumeRoleWithWebIdentity"]
    condition {
      test     = "StringLike"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub"
      values = [
        "system:serviceaccount:${local.compute_namespace_prefix}*:${local.spark_service_account}",
      ]
    }
    condition {
      test     = "StringEquals"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "spark_compute_execution" {
  name               = "${local.name_prefix}-spark-compute-execution"
  assume_role_policy = data.aws_iam_policy_document.spark_compute_assume_role.json
  description        = "IAM role for Spark compute jobs submitted through Crucible"

  tags = {
    Name = "${local.name_prefix}-spark-compute-execution"
  }
}

data "aws_iam_policy_document" "spark_compute_s3_policy" {
  statement {
    effect = "Allow"
    actions = [
      "s3:DeleteObject",
      "s3:GetBucketLocation",
      "s3:GetObject",
      "s3:ListBucket",
      "s3:PutObject",
    ]
    resources = flatten([
      for bucket in local.spark_compute_s3_buckets : [
        "arn:aws:s3:::${bucket}",
        "arn:aws:s3:::${bucket}/*",
      ]
    ])
  }
}

resource "aws_iam_policy" "spark_compute_s3" {
  name        = "${local.name_prefix}-spark-compute-s3-policy"
  description = "S3 access policy for Spark compute jobs"
  policy      = data.aws_iam_policy_document.spark_compute_s3_policy.json
}

resource "aws_iam_role_policy_attachment" "spark_compute_s3" {
  role       = aws_iam_role.spark_compute_execution.name
  policy_arn = aws_iam_policy.spark_compute_s3.arn
}

data "aws_iam_policy_document" "spark_compute_dynamodb_policy" {
  statement {
    effect = "Allow"
    actions = [
      "dynamodb:BatchGetItem",
      "dynamodb:BatchWriteItem",
      "dynamodb:CreateTable",
      "dynamodb:CreateTableReplica",
      "dynamodb:ListTables",
      "dynamodb:DeleteItem",
      "dynamodb:DeleteTable",
      "dynamodb:DeleteTableReplica",
      "dynamodb:DescribeImport",
      "dynamodb:DescribeTable",
      "dynamodb:GetItem",
      "dynamodb:ImportTable",
      "dynamodb:PutItem",
      "dynamodb:Query",
      "dynamodb:Scan",
      "dynamodb:UpdateItem",
      "dynamodb:UpdateTable",
      "dynamodb:UpdateTimeToLive",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "spark_compute_dynamodb" {
  name   = "${local.name_prefix}-spark-compute-dynamodb"
  role   = aws_iam_role.spark_compute_execution.id
  policy = data.aws_iam_policy_document.spark_compute_dynamodb_policy.json
}

data "aws_iam_policy_document" "spark_compute_cloudwatch_logs_policy" {
  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
      "logs:PutLogEvents",
    ]
    resources = ["*"]
  }

  # DynamoDB import calls this as the caller when it creates its log group.
  statement {
    effect    = "Allow"
    actions   = ["logs:PutRetentionPolicy"]
    resources = ["arn:${data.aws_partition.current.partition}:logs:${local.cloud_args.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws-dynamodb/imports*"]
  }
}

resource "aws_iam_role_policy" "spark_compute_cloudwatch_logs" {
  name   = "${local.name_prefix}-spark-compute-cloudwatch-logs"
  role   = aws_iam_role.spark_compute_execution.id
  policy = data.aws_iam_policy_document.spark_compute_cloudwatch_logs_policy.json
}

data "aws_iam_policy_document" "spark_compute_glue_policy" {
  statement {
    effect = "Allow"
    actions = [
      "glue:BatchCreatePartition",
      "glue:BatchDeletePartition",
      "glue:BatchGetPartition",
      "glue:BatchUpdatePartition",
      "glue:CreatePartition",
      "glue:CreateTable",
      "glue:DeletePartition",
      "glue:DeleteTable",
      "glue:GetDatabase",
      "glue:GetDatabases",
      "glue:GetPartition",
      "glue:GetPartitions",
      "glue:GetTable",
      "glue:GetTables",
      "glue:UpdatePartition",
      "glue:UpdateTable",
    ]
    resources = [
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:catalog",
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:database/*",
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:table/*/*",
    ]
  }
}

resource "aws_iam_role_policy" "spark_compute_glue" {
  name   = "${local.name_prefix}-spark-compute-glue"
  role   = aws_iam_role.spark_compute_execution.id
  policy = data.aws_iam_policy_document.spark_compute_glue_policy.json
}

data "aws_iam_policy_document" "flink_compute_assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }
    actions = ["sts:AssumeRoleWithWebIdentity"]
    condition {
      test     = "StringLike"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub"
      values   = ["system:serviceaccount:${local.compute_namespace_prefix}*:${local.flink_service_account}"]
    }
    condition {
      test     = "StringEquals"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "flink_compute_execution" {
  name               = "${local.name_prefix}-flink-compute-execution"
  assume_role_policy = data.aws_iam_policy_document.flink_compute_assume_role.json
  description        = "IAM role for Flink compute jobs submitted through Crucible"

  tags = {
    Name = "${local.name_prefix}-flink-compute-execution"
  }
}

data "aws_iam_policy_document" "flink_compute_s3_policy" {
  statement {
    effect = "Allow"
    actions = [
      "s3:DeleteObject",
      "s3:GetBucketLocation",
      "s3:GetObject",
      "s3:ListBucket",
      "s3:PutObject",
    ]
    resources = flatten([
      for bucket in local.flink_compute_s3_buckets : [
        "arn:aws:s3:::${bucket}",
        "arn:aws:s3:::${bucket}/*",
      ]
    ])
  }

  dynamic "statement" {
    for_each = length(local.cloud_args.additional_flink_readonly_s3_buckets) > 0 ? [1] : []

    content {
      sid    = "ReadOnlyExternalBuckets"
      effect = "Allow"
      actions = [
        "s3:GetBucketLocation",
        "s3:GetObject",
        "s3:ListBucket",
      ]
      resources = flatten([
        for bucket in local.cloud_args.additional_flink_readonly_s3_buckets : [
          "arn:aws:s3:::${bucket}",
          "arn:aws:s3:::${bucket}/*",
        ]
      ])
    }
  }
}

resource "aws_iam_policy" "flink_compute_s3" {
  name        = "${local.name_prefix}-flink-compute-s3-policy"
  description = "S3 access policy for Flink compute jobs"
  policy      = data.aws_iam_policy_document.flink_compute_s3_policy.json
}

resource "aws_iam_role_policy_attachment" "flink_compute_s3" {
  role       = aws_iam_role.flink_compute_execution.name
  policy_arn = aws_iam_policy.flink_compute_s3.arn
}

data "aws_iam_policy_document" "flink_kinesis_policy" {
  statement {
    effect = "Allow"
    actions = [
      "kinesis:DescribeStream",
      "kinesis:DescribeStreamSummary",
      "kinesis:GetRecords",
      "kinesis:GetShardIterator",
      "kinesis:ListShards",
      "kinesis:ListStreams",
      "kinesis:SubscribeToShard",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "flink_compute_kinesis" {
  name   = "${local.name_prefix}-flink-compute-kinesis"
  role   = aws_iam_role.flink_compute_execution.id
  policy = data.aws_iam_policy_document.flink_kinesis_policy.json
}

data "aws_iam_policy_document" "flink_dynamodb_policy" {
  statement {
    effect = "Allow"
    actions = [
      "dynamodb:BatchGetItem",
      "dynamodb:BatchWriteItem",
      "dynamodb:CreateTable",
      "dynamodb:CreateTableReplica",
      "dynamodb:DeleteItem",
      "dynamodb:DescribeTable",
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:Query",
      "dynamodb:Scan",
      "dynamodb:UpdateItem",
      "dynamodb:UpdateTable",
      "dynamodb:UpdateTimeToLive",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "flink_compute_dynamodb" {
  name   = "${local.name_prefix}-flink-compute-dynamodb"
  role   = aws_iam_role.flink_compute_execution.id
  policy = data.aws_iam_policy_document.flink_dynamodb_policy.json
}

data "aws_iam_policy_document" "flink_glue_schema_registry_policy" {
  statement {
    effect = "Allow"
    actions = [
      "glue:GetRegistry",
      "glue:GetSchemaByDefinition",
      "glue:GetSchemaVersion",
      "glue:ListSchemaVersions",
    ]
    resources = [
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:registry/${local.glue_registry_name}",
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:schema/${local.glue_registry_name}/*",
    ]
  }
}

resource "aws_iam_role_policy" "flink_compute_glue_schema_registry" {
  name   = "${local.name_prefix}-flink-compute-glue-schema-registry"
  role   = aws_iam_role.flink_compute_execution.id
  policy = data.aws_iam_policy_document.flink_glue_schema_registry_policy.json
}

data "aws_iam_policy_document" "flink_compute_glue_catalog_policy" {
  statement {
    effect = "Allow"
    actions = [
      "glue:GetDatabase",
      "glue:GetDatabases",
      "glue:GetPartition",
      "glue:GetPartitions",
      "glue:GetTable",
      "glue:GetTables",
    ]
    resources = [
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:catalog",
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:database/*",
      "arn:aws:glue:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:table/*/*",
    ]
  }
}

resource "aws_iam_role_policy" "flink_compute_glue_catalog" {
  name   = "${local.name_prefix}-flink-compute-glue-catalog"
  role   = aws_iam_role.flink_compute_execution.id
  policy = data.aws_iam_policy_document.flink_compute_glue_catalog_policy.json
}

# ===================================================================
# Databricks service principal secrets (giga tile / batch Iceberg reads).
# Jobs resolve DATABRICKS_CLIENT_SECRET_VAULT_URI and
# DATABRICKS_CREDENTIAL_VAULT_URI at startup; the hub never holds them.
# Access is granted when databricks_client_id is provided in cloud_args.
# Secret values are managed outside Terraform.
# ===================================================================

resource "aws_iam_policy" "databricks_secrets_policy" {
  count       = try(trimspace(local.cloud_args.databricks_client_id), "") != "" ? 1 : 0
  name        = "${local.name_prefix}-DatabricksSecretsReadAccess"
  description = "Allows reading the Databricks service principal secrets from Secrets Manager"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
        ]
        Resource = [
          data.aws_secretsmanager_secret.databricks["client_secret"].arn,
          data.aws_secretsmanager_secret.databricks["credential"].arn,
        ]
      }
      ], [
      for name, key in data.aws_kms_key.databricks : {
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = [key.arn]
        Condition = {
          StringEquals = {
            "kms:ViaService"                  = "secretsmanager.${split(":", data.aws_secretsmanager_secret.databricks[name].arn)[3]}.amazonaws.com"
            "kms:EncryptionContext:SecretARN" = data.aws_secretsmanager_secret.databricks[name].arn
          }
        }
      } if key.key_manager == "CUSTOMER"
    ])
  })
}

# Flink compute pods need to resolve the vault URI refs at job startup.
resource "aws_iam_role_policy_attachment" "flink_compute_databricks_secrets" {
  count      = try(trimspace(local.cloud_args.databricks_client_id), "") != "" ? 1 : 0
  role       = aws_iam_role.flink_compute_execution.name
  policy_arn = aws_iam_policy.databricks_secrets_policy[0].arn
}

# Ray head, worker, and submitter pods also use the Spark service account and
# this execution role, so this attachment covers training secret resolution.
# Spark compute pods resolve the same refs. A batch Iceberg job reads its catalog
# OAuth config from DATABRICKS_CLIENT_SECRET_VAULT_URI at startup, so without this
# the driver is denied on GetSecretValue and the write fails as
# "Not authorized: invalid_client: Missing client authentication" — which reads
# like bad credentials rather than a missing grant.
resource "aws_iam_role_policy_attachment" "spark_compute_databricks_secrets" {
  count      = try(trimspace(local.cloud_args.databricks_client_id), "") != "" ? 1 : 0
  role       = aws_iam_role.spark_compute_execution.name
  policy_arn = aws_iam_policy.databricks_secrets_policy[0].arn
}

# Orchestration IRSA covers hub + eval pods.
resource "aws_iam_role_policy_attachment" "orchestration_irsa_databricks_secrets" {
  count      = try(trimspace(local.cloud_args.databricks_client_id), "") != "" ? 1 : 0
  role       = aws_iam_role.orchestration_irsa.name
  policy_arn = aws_iam_policy.databricks_secrets_policy[0].arn
}

data "aws_iam_policy_document" "flink_msk_policy" {
  count = local.cloud_args.msk_cluster_arn != "" ? 1 : 0

  statement {
    effect = "Allow"
    actions = [
      "kafka-cluster:AlterCluster",
      "kafka-cluster:DescribeCluster",
      "kafka-cluster:DescribeClusterDynamicConfiguration",
      "kafka-cluster:Connect",
    ]
    resources = [local.cloud_args.msk_cluster_arn]
  }

  statement {
    effect = "Allow"
    actions = [
      "kafka-cluster:AlterTopic",
      "kafka-cluster:AlterTopicDynamicConfiguration",
      "kafka-cluster:CreateTopic",
      "kafka-cluster:DeleteTopic",
      "kafka-cluster:DescribeTopic",
      "kafka-cluster:DescribeTopicDynamicConfiguration",
    ]
    resources = ["${local.msk_topic_arn_prefix}/*"]
  }

  statement {
    effect = "Allow"
    actions = [
      "kafka-cluster:AlterGroup",
      "kafka-cluster:DescribeGroup",
      "kafka-cluster:ReadData",
      "kafka-cluster:WriteData",
    ]
    resources = [
      "${local.msk_topic_arn_prefix}/*",
      "${local.msk_group_arn_prefix}/*",
    ]
  }
}

resource "aws_iam_role_policy" "flink_compute_msk" {
  count  = local.cloud_args.msk_cluster_arn != "" ? 1 : 0
  name   = "${local.name_prefix}-flink-compute-msk"
  role   = aws_iam_role.flink_compute_execution.id
  policy = data.aws_iam_policy_document.flink_msk_policy[0].json
}

data "aws_iam_policy_document" "polaris_storage_assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = [aws_iam_role.orchestration_irsa.arn]
    }
    actions = ["sts:AssumeRole"]
    condition {
      test     = "StringEquals"
      variable = "sts:ExternalId"
      values   = [local.polaris_storage_external_id]
    }
  }
}

resource "aws_iam_role" "polaris_storage" {
  name               = "${local.name_prefix}-polaris-storage"
  assume_role_policy = data.aws_iam_policy_document.polaris_storage_assume_role.json
  description        = "Storage credential vending role for the Polaris catalog"

  tags = {
    Name = "${local.name_prefix}-polaris-storage"
  }
}

data "aws_iam_policy_document" "polaris_storage" {
  statement {
    effect = "Allow"
    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
      "s3:ListBucketMultipartUploads",
    ]
    resources = [
      for bucket in local.polaris_storage_allowed_buckets : "arn:aws:s3:::${bucket}"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:AbortMultipartUpload",
      "s3:DeleteObject",
      "s3:GetObject",
      "s3:ListMultipartUploadParts",
      "s3:PutObject",
    ]
    resources = [
      for bucket in local.polaris_storage_allowed_buckets : "arn:aws:s3:::${bucket}/*"
    ]
  }

  dynamic "statement" {
    for_each = length(local.polaris_storage_allowed_kms_keys) > 0 ? [1] : []
    content {
      effect = "Allow"
      actions = [
        "kms:Decrypt",
        "kms:DescribeKey",
        "kms:Encrypt",
        "kms:GenerateDataKey*",
        "kms:ReEncrypt*",
      ]
      resources = local.polaris_storage_allowed_kms_keys
    }
  }
}

resource "aws_iam_role_policy" "polaris_storage" {
  name   = "${local.name_prefix}-polaris-storage"
  role   = aws_iam_role.polaris_storage.id
  policy = data.aws_iam_policy_document.polaris_storage.json
}

# Cost export reads the CUR 2.0 export as the Spark role. The export usually lives in the payer
# account, whose bucket policy must also allow this account (see README, Cost tracking).
data "aws_iam_policy_document" "spark_compute_cost_export" {
  count = local.cost_tracking_enabled ? 1 : 0

  statement {
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:aws:s3:::${local.cost_cur_bucket}"]
  }

  statement {
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${local.cost_cur_bucket}/${local.cost_cur_prefix}/*"]
  }
}

resource "aws_iam_role_policy" "spark_compute_cost_export" {
  count = local.cost_tracking_enabled ? 1 : 0

  name   = "${local.name_prefix}-spark-compute-cost-export"
  role   = aws_iam_role.spark_compute_execution.id
  policy = data.aws_iam_policy_document.spark_compute_cost_export[0].json
}
