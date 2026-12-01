package main

import rego.v1

test_eu_provider_allowed if {
	count(deny) == 0 with input as {"provider": {"aws": [{"region": "eusc-de-east-1"}]}}
}

test_variable_reference_allowed if {
	count(deny) == 0 with input as {"provider": {"aws": [{"region": "${var.region}"}]}}
}

test_us_provider_denied if {
	count(deny) == 1 with input as {"provider": {"aws": [{"region": "us-east-1"}]}}
}

test_london_is_not_eu if {
	count(deny) == 1 with input as {"provider": {"aws": [{"alias": "uk", "region": "eu-west-2"}]}}
}

test_variable_default_denied if {
	msgs := deny with input as {"variable": {"region": [{"default": "us-west-2", "type": "${string}"}]}}
	some msg in msgs
	contains(msg, "us-west-2")
}

test_eu_variable_default_allowed if {
	count(deny) == 0 with input as {"variable": {"region": [{"default": "eu-central-1"}]}}
}
