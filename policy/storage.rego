package main

import rego.v1

# Combine files from one root module so bucket references resolve across files.
protected_bucket(name) if {
	block := input[_].contents.resource.aws_s3_bucket_public_access_block[_][_]
	block.bucket == sprintf("${aws_s3_bucket.%s.id}", [name])
	block.block_public_acls == true
	block.block_public_policy == true
	block.ignore_public_acls == true
	block.restrict_public_buckets == true
}

deny contains sprintf("aws_s3_bucket.%s requires all four public access blocks", [name]) if {
	some name, _ in input[_].contents.resource.aws_s3_bucket
	not protected_bucket(name)
}

deny contains sprintf("google_storage_bucket.%s must enforce public access prevention", [name]) if {
	some name, buckets in input[_].contents.resource.google_storage_bucket
	object.get(buckets[_], "public_access_prevention", "") != "enforced"
}

deny contains sprintf("azurerm_storage_container.%s must be private", [name]) if {
	some name, containers in input[_].contents.resource.azurerm_storage_container
	object.get(containers[_], "container_access_type", "private") != "private"
}

deny contains sprintf("%s.%s must enable %s", [kind, name, field]) if {
	some kind, field in {"aws_db_instance": "storage_encrypted", "aws_ebs_volume": "encrypted"}
	some name, resources in input[_].contents.resource[kind]
	object.get(resources[_], field, false) != true
}

deny contains sprintf("aws_launch_template.%s must encrypt EBS volumes", [name]) if {
	some name, templates in input[_].contents.resource.aws_launch_template
	volume := templates[_].block_device_mappings[_].ebs[_]
	object.get(volume, "encrypted", false) != true
}

deny contains "Run conftest test --combine on one module at a time" if {
	not is_array(input)
}
