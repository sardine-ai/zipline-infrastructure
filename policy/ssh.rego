package main

import rego.v1

ingress contains [sprintf("aws_security_group.%s", [name]), rule] if {
	some name, groups in input[_].contents.resource.aws_security_group
	rule := groups[_].ingress[_]
}

ingress contains [sprintf("aws_security_group_rule.%s", [name]), rule] if {
	some name, rules in input[_].contents.resource.aws_security_group_rule
	some rule in rules
	rule.type == "ingress"
}

ingress contains [sprintf("aws_vpc_security_group_ingress_rule.%s", [name]), rules[_]] if {
	some name, rules in input[_].contents.resource.aws_vpc_security_group_ingress_rule
}

public_source(rule) if {
	some field in ["cidr_blocks", "ipv6_cidr_blocks"]
	rule[field][_] in {"0.0.0.0/0", "::/0"}
}

public_source(rule) if {
	some field in ["cidr_ipv4", "cidr_ipv6"]
	rule[field] in {"0.0.0.0/0", "::/0"}
}

allows_ssh(rule) if {
	some field in ["protocol", "ip_protocol"]
	rule[field] in {"-1", -1, "all"}
}

allows_ssh(rule) if {
	some field in ["protocol", "ip_protocol"]
	rule[field] in {"tcp", "6", 6}
	to_number(rule.from_port) <= 22
	to_number(rule.to_port) >= 22
}

deny contains sprintf("%s allows public SSH ingress", [address]) if {
	some pair in ingress
	[address, rule] := pair
	public_source(rule)
	allows_ssh(rule)
}
