# Policy-as-code: no Terraform in this repo may point at a non-EU region.
# Runs in CI on every pull request (conftest, HCL2 parser), before anyone can
# `terraform apply`. The SCP in terraform/landing-zone enforces the same rule
# again at the AWS API, so a mistake has to get past both.
package main

import rego.v1

# EU member-state regions only. eu-west-2 (London) and eu-central-2 (Zurich)
# are in Europe but outside the EU, so they are not allowed.
eu_regions := {
	"eusc-de-east-1",
	"eu-central-1",
	"eu-west-1",
	"eu-west-3",
	"eu-north-1",
	"eu-south-1",
	"eu-south-2",
}

# A literal region anywhere, e.g. provider "aws" { region = "us-east-1" }
deny contains msg if {
	walk(input, [path, value])
	count(path) > 0
	path[count(path) - 1] == "region"
	is_string(value)
	not startswith(value, "${")
	not eu_regions[value]
	msg := sprintf("non-EU region %q set at %v", [value, path])
}

# A default for any variable whose name mentions "region"
deny contains msg if {
	walk(input, [path, value])
	count(path) > 2
	path[0] == "variable"
	contains(path[1], "region")
	path[count(path) - 1] == "default"
	is_string(value)
	not eu_regions[value]
	msg := sprintf("variable %q defaults to non-EU region %q", [path[1], value])
}
