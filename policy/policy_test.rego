package main

import rego.v1

module_files(resources) := [{"contents": {"resource": resources}}]

test_public_ssh if {
	resources := {
		"aws_security_group": {"inline": [{"ingress": [{"protocol": "tcp", "from_port": 20, "to_port": 30, "cidr_blocks": ["0.0.0.0/0"]}]}]},
		"aws_security_group_rule": {"legacy": [{"type": "ingress", "protocol": "-1", "ipv6_cidr_blocks": ["::/0"]}]},
		"aws_vpc_security_group_ingress_rule": {"modern": [{"ip_protocol": "tcp", "from_port": 22, "to_port": 22, "cidr_ipv4": "0.0.0.0/0"}]},
	}
	results := deny with input as module_files(resources)
	count(results) == 3
}

test_allowed_traffic if {
	rules := {
		"private": [{"type": "ingress", "protocol": "-1", "cidr_blocks": ["10.0.0.0/8"]}],
		"https": [{"type": "ingress", "protocol": "tcp", "from_port": 443, "to_port": 443, "cidr_blocks": ["0.0.0.0/0"]}],
		"out": [{"type": "egress", "protocol": "-1", "cidr_blocks": ["0.0.0.0/0"]}],
	}
	results := deny with input as module_files({"aws_security_group_rule": rules})
	count(results) == 0
}

test_unsafe_storage if {
	resources := {
		"aws_s3_bucket": {"missing": [{}]},
		"google_storage_bucket": {"inherited": [{}]},
		"azurerm_storage_container": {"public": [{"container_access_type": "blob"}]},
		"aws_db_instance": {"db": [{"storage_encrypted": false}]},
		"aws_ebs_volume": {"disk": [{}]},
		"aws_launch_template": {"nodes": [{"block_device_mappings": [{"ebs": [{"encrypted": false}]}]}]},
	}
	results := deny with input as module_files(resources)
	count(results) == 6
}

test_bucket_protection_across_files if {
	buckets := module_files({"aws_s3_bucket": {"logs": [{}]}})
	block := {
		"bucket": "${aws_s3_bucket.logs.id}",
		"block_public_acls": true,
		"block_public_policy": true,
		"ignore_public_acls": true,
		"restrict_public_buckets": true,
	}
	every enabled in [true, false] {
		settings := object.union(block, {"block_public_policy": enabled})
		blocks := module_files({"aws_s3_bucket_public_access_block": {"logs": [settings]}})
		results := deny with input as array.concat(buckets, blocks)
		count(results) == 0 == enabled
	}
}
