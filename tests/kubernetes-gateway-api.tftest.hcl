# Mock (offline) provider
mock_provider "aws" {
  source = "./tests/mocks/aws"
}

mock_provider "datadog" {}
mock_provider "datadog" {
  alias = "synthetics"
}

mock_provider "cloudflare" {}

mock_provider "kubernetes" {
  source = "./tests/mocks/kubernetes"
}

variables {
  kubernetes_provider_enabled = false
}

# =============================================================================
# Test: Gateway API LBs disabled by default
# =============================================================================
run "gateway_api_disabled_by_default" {
  command = plan

  assert {
    condition     = var.gateway_api_external_enabled == false
    error_message = "Gateway API external should be disabled by default"
  }

  assert {
    condition     = var.gateway_api_internal_enabled == false
    error_message = "Gateway API internal should be disabled by default"
  }
}

# =============================================================================
# Test: Shared cert reused from external_cert_arn
# =============================================================================
run "gateway_api_cert_reuses_external" {
  command = plan

  assert {
    condition     = var.external_cert_arn != null
    error_message = "external_cert_arn should be set from tfvars"
  }
}

# =============================================================================
# Test: Shared TLS listener version defaults
# =============================================================================
run "gateway_api_tls_defaults" {
  command = plan

  assert {
    condition     = var.external_tls_listener_version == "1.3"
    error_message = "External TLS listener version should default to 1.3"
  }

  assert {
    condition     = var.internal_tls_listener_version == "1.3"
    error_message = "Internal TLS listener version should default to 1.3"
  }
}

# =============================================================================
# Test: gateway_api_lb_name_prefix defaults to cluster_name when short enough
# =============================================================================
run "gateway_api_lb_prefix_defaults_to_cluster_name" {
  command = plan

  assert {
    condition     = local.gateway_api_lb_name_prefix == var.cluster_name
    error_message = "gateway_api_lb_name_prefix should default to cluster_name"
  }
}

# =============================================================================
# Test: Long cluster_name with gateway enabled requires explicit prefix
# =============================================================================
run "gateway_api_lb_prefix_required_when_cluster_name_too_long" {
  command = plan

  variables {
    cluster_name                 = "this-is-a-very-long-cluster-name-exceeding-limit"
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_lb_name_prefix   = "short-prefix"
  }

  assert {
    condition     = local.gateway_api_lb_name_prefix == "short-prefix"
    error_message = "gateway_api_lb_name_prefix should use explicit value"
  }
}

# =============================================================================
# Test: Long cluster_name without gateway enabled does not require prefix
# =============================================================================
run "gateway_api_lb_prefix_not_required_when_gateway_disabled" {
  command = plan

  variables {
    cluster_name = "this-is-a-very-long-cluster-name-exceeding-limit"
  }

  assert {
    condition     = local.gateway_api_lb_name_prefix == "this-is-a-very-long-cluster-name-exceeding-limit"
    error_message = "gateway_api_lb_name_prefix should default to cluster_name when gateway is disabled"
  }
}

# =============================================================================
# Test: cluster_name with region suffix gets trimmed
# =============================================================================
run "gateway_api_lb_prefix_trims_region_suffix" {
  command = plan

  variables {
    cluster_name = "my-cluster-us-east-1"
  }

  assert {
    condition     = local.gateway_api_lb_name_prefix == "my-cluster"
    error_message = "gateway_api_lb_name_prefix should trim the -region suffix from cluster_name"
  }
}

# =============================================================================
# Test: cluster_name without region suffix stays unchanged
# =============================================================================
run "gateway_api_lb_prefix_no_trim_without_region" {
  command = plan

  variables {
    cluster_name = "my-cluster"
  }

  assert {
    condition     = local.gateway_api_lb_name_prefix == "my-cluster"
    error_message = "gateway_api_lb_name_prefix should keep cluster_name unchanged when no region suffix"
  }
}

# =============================================================================
# Test: Long cluster_name + gateway enabled + no prefix → plan must fail
# =============================================================================
run "gateway_api_lb_prefix_missing_long_name_fails" {
  command = plan

  variables {
    cluster_name                 = "this-is-a-very-long-cluster-name-exceeding-limit"
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
  }

  expect_failures = [
    terraform_data.gateway_api_lb_name_validation,
  ]
}

# =============================================================================
# Test: Internal-only gateway does not require external_cert_arn
# =============================================================================
run "gateway_api_internal_only_no_external_cert" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    external_cert_arn            = null
    internal_cert_arn            = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
  }

  assert {
    condition     = local.effective_internal_cert_arn == "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    error_message = "effective_internal_cert_arn should use internal_cert_arn when external_cert_arn is null"
  }
}

# =============================================================================
# Test: Internal-only gateway with internal_nlb_acm_arn fallback
# =============================================================================
run "gateway_api_internal_only_nlb_acm_fallback" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    external_cert_arn            = null
    internal_cert_arn            = ""
    internal_nlb_acm_arn         = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
  }

  assert {
    condition     = local.effective_internal_cert_arn == "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    error_message = "effective_internal_cert_arn should fall back to internal_nlb_acm_arn"
  }
}

# =============================================================================
# Test: Internal-only gateway with no cert at all must fail
# =============================================================================
run "gateway_api_internal_only_no_cert_fails" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    external_cert_arn            = null
    internal_cert_arn            = ""
    internal_nlb_acm_arn         = ""
  }

  expect_failures = [
    var.internal_cert_arn,
  ]
}

# =============================================================================
# Test: gateway_api_int_alb_extra_certificates defaults to empty (no certificates key)
# =============================================================================
run "gateway_api_int_alb_extra_certs_default_empty" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    internal_cert_arn            = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
  }

  assert {
    condition     = !contains(keys(local.gateway_api_int_alb_listener_configs[0]), "certificates")
    error_message = "certificates key should be absent when gateway_api_int_alb_extra_certificates is empty"
  }
}

# =============================================================================
# Test: gateway_api_int_alb_extra_certificates appends SNI certs to the default listener
# =============================================================================
run "gateway_api_int_alb_extra_certs_appended" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    internal_cert_arn            = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    gateway_api_int_alb_extra_certificates = [
      "arn:aws:acm:us-east-1:123412341234:certificate/99887766-1312-abcd-qwer-1a2s3d4f5g6h"
    ]
  }

  assert {
    condition     = length(local.gateway_api_int_alb_listener_configs[0].certificates) == 1 && contains(local.gateway_api_int_alb_listener_configs[0].certificates, "arn:aws:acm:us-east-1:123412341234:certificate/99887766-1312-abcd-qwer-1a2s3d4f5g6h")
    error_message = "extra certificates should appear as SNI certificates on the internal ALB listener"
  }

  assert {
    condition     = local.gateway_api_int_alb_listener_configs[0].defaultCertificate == "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    error_message = "defaultCertificate should still resolve from the internal cert"
  }
}

# =============================================================================
# Test: full listener override ignores gateway_api_int_alb_extra_certificates
# =============================================================================
run "gateway_api_int_alb_extra_certs_ignored_on_override" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    internal_cert_arn            = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    gateway_api_int_alb_extra_certificates = [
      "arn:aws:acm:us-east-1:123412341234:certificate/99887766-1312-abcd-qwer-1a2s3d4f5g6h"
    ]
    gateway_api_int_alb_listener_configs = [{
      protocolPort       = "HTTPS:443"
      defaultCertificate = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    }]
  }

  assert {
    condition     = !contains(keys(local.gateway_api_int_alb_listener_configs[0]), "certificates")
    error_message = "extra certificates must be ignored when a full listener override is provided"
  }
}

# =============================================================================
# Test: gateway_api_ext_alb_extra_certificates defaults to empty (no certificates key)
# =============================================================================
run "gateway_api_ext_alb_extra_certs_default_empty" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
  }

  assert {
    condition     = !contains(keys(local.gateway_api_ext_alb_listener_configs[0]), "certificates")
    error_message = "certificates key should be absent when gateway_api_ext_alb_extra_certificates is empty"
  }
}

# =============================================================================
# Test: gateway_api_ext_alb_extra_certificates appends SNI certs to the default listener
# =============================================================================
run "gateway_api_ext_alb_extra_certs_appended" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_ext_alb_extra_certificates = [
      "arn:aws:acm:us-east-1:123412341234:certificate/99887766-1312-abcd-qwer-1a2s3d4f5g6h"
    ]
  }

  assert {
    condition     = length(local.gateway_api_ext_alb_listener_configs[0].certificates) == 1 && contains(local.gateway_api_ext_alb_listener_configs[0].certificates, "arn:aws:acm:us-east-1:123412341234:certificate/99887766-1312-abcd-qwer-1a2s3d4f5g6h")
    error_message = "extra certificates should appear as SNI certificates on the external ALB listener"
  }
}

# =============================================================================
# Test: full external listener override ignores gateway_api_ext_alb_extra_certificates
# =============================================================================
run "gateway_api_ext_alb_extra_certs_ignored_on_override" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_ext_alb_extra_certificates = [
      "arn:aws:acm:us-east-1:123412341234:certificate/99887766-1312-abcd-qwer-1a2s3d4f5g6h"
    ]
    gateway_api_ext_alb_listener_configs = [{
      protocolPort       = "HTTPS:443"
      defaultCertificate = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    }]
  }

  assert {
    condition     = !contains(keys(local.gateway_api_ext_alb_listener_configs[0]), "certificates")
    error_message = "extra certificates must be ignored when a full listener override is provided"
  }
}

# =============================================================================
# Test: K8s manifests disabled by default (gateway_api_*_enabled = false)
# =============================================================================
run "gateway_api_k8s_manifests_disabled_by_default" {
  command = plan

  assert {
    condition     = length(kubernetes_manifest.gateway_api_crds) == 0
    error_message = "CRDs should not be created when gateway API is disabled"
  }

  assert {
    condition     = length(kubernetes_manifest.gateway_class_alb) == 0
    error_message = "GatewayClass aws-alb should not be created when gateway API is disabled"
  }

  assert {
    condition     = length(kubernetes_manifest.gateway_class_nlb) == 0
    error_message = "GatewayClass aws-nlb should not be created when gateway API is disabled"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_ext_alb) == 0
    error_message = "External ALB Gateway should not be created when gateway API is disabled"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_int_alb) == 0
    error_message = "Internal ALB Gateway should not be created when gateway API is disabled"
  }
}

# =============================================================================
# Test: K8s manifests created when external gateway API is enabled
# =============================================================================
run "gateway_api_k8s_manifests_external_enabled" {
  command = plan

  variables {
    kubernetes_provider_enabled  = true
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_lb_name_prefix   = "test"
  }

  assert {
    condition     = length(kubernetes_manifest.gateway_api_crds) == 18
    error_message = "All 18 Gateway API (experimental) + AWS LBC resources should be created"
  }

  assert {
    condition = alltrue([
      for route in ["tcproutes", "tlsroutes", "udproutes"] :
      length(setsubtract(["v1", "v1alpha2"], [
        for v in local.gateway_api_crds["CustomResourceDefinition/${route}.gateway.networking.k8s.io"].spec.versions : v.name if v.served
      ])) == 0
    ])
    error_message = "L4 routes must serve v1 for LBC 3.8 and v1alpha2 for existing routes."
  }

  assert {
    condition = alltrue([
      for crd in local._aws_lbc_crd_docs :
      one([for v in crd.spec.versions : v.name if v.storage && v.served]) == "v1" &&
      contains([for v in crd.spec.versions : v.name if v.served], "v1beta1")
    ])
    error_message = "AWS Gateway CRDs must store v1 and keep serving existing v1beta1 configurations."
  }

  assert {
    condition     = length(kubernetes_manifest.gateway_class_alb) == 1
    error_message = "GatewayClass aws-alb should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gateway_class_nlb) == 1
    error_message = "GatewayClass aws-nlb should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_ext_alb) == 1
    error_message = "External ALB Gateway should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_ext_alb_config) == 1
    error_message = "External ALB LoadBalancerConfiguration should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_ext_nlb) == 1
    error_message = "External NLB Gateway should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_ext_nlb_config) == 1
    error_message = "External NLB LoadBalancerConfiguration should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_int_alb) == 0
    error_message = "Internal ALB Gateway should not be created when only external is enabled"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_int_nlb) == 0
    error_message = "Internal NLB Gateway should not be created when only external is enabled"
  }
}

# =============================================================================
# Test: K8s manifests created when internal gateway API is enabled
# =============================================================================
run "gateway_api_k8s_manifests_internal_enabled" {
  command = plan

  variables {
    kubernetes_provider_enabled  = true
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    gateway_api_lb_name_prefix   = "test"
  }

  assert {
    condition     = length(kubernetes_manifest.gateway_class_alb) == 1
    error_message = "GatewayClass aws-alb should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_int_alb) == 1
    error_message = "Internal ALB Gateway should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_int_alb_config) == 1
    error_message = "Internal ALB LoadBalancerConfiguration should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_int_nlb) == 1
    error_message = "Internal NLB Gateway should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_int_nlb_config) == 1
    error_message = "Internal NLB LoadBalancerConfiguration should be created"
  }

  assert {
    condition     = length(kubernetes_manifest.gw_ext_alb) == 0
    error_message = "External ALB Gateway should not be created when only internal is enabled"
  }
}

# =============================================================================
# Test: gateway_api_lb_name_prefix empty string fails validation (not eval error)
# =============================================================================
run "gateway_api_lb_name_prefix_empty_string_fails_validation" {
  command = plan

  variables {
    gateway_api_lb_name_prefix = ""
  }

  expect_failures = [
    var.gateway_api_lb_name_prefix,
  ]
}

# =============================================================================
# Test: mTLS enabled by default (mtls_enabled=true, open_to_all=false)
# =============================================================================
run "gateway_api_mtls_enabled_by_default" {
  command = plan

  variables {
    kubernetes_provider_enabled  = true
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_lb_name_prefix   = "test"
  }

  assert {
    condition     = var.mtls_s3_key == "ca_cert/RootCA.pem"
    error_message = "The external ALB should use the existing root CA bundle by default"
  }

  assert {
    condition     = local._ext_alb_mtls_config != null
    error_message = "mTLS config should be set when mtls_enabled=true and open_to_all=false"
  }

  assert {
    condition     = local._ext_alb_mtls_config.mode == "verify"
    error_message = "mTLS mode should be 'verify'"
  }

  assert {
    condition     = contains(keys(local.gateway_api_ext_alb_listener_configs[0]), "mutualAuthentication")
    error_message = "Default ext ALB listener config should include mutualAuthentication"
  }
}

run "gateway_api_mtls_null_ca_bundle_key_uses_default" {
  command = plan

  variables {
    mtls_s3_key = null
  }

  assert {
    condition     = var.mtls_s3_key == "ca_cert/RootCA.pem"
    error_message = "A null CA bundle key should use the existing root CA bundle"
  }
}

run "gateway_api_mtls_custom_ca_bundle_key" {
  command = plan

  variables {
    kubernetes_provider_enabled  = true
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_lb_name_prefix   = "test"
    mtls_s3_key                  = "ca_cert/WFCA.pem"
  }

  assert {
    condition     = var.mtls_s3_key == "ca_cert/WFCA.pem" && local._ext_alb_mtls_config.mode == "verify"
    error_message = "The external ALB should support a custom CA bundle in verify mode"
  }
}

# =============================================================================
# Test: mTLS disabled when open_to_all=true
# =============================================================================
run "gateway_api_mtls_disabled_when_open_to_all" {
  command = plan

  variables {
    kubernetes_provider_enabled  = true
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_lb_name_prefix   = "test"
    open_to_all                  = true
  }

  assert {
    condition     = local._ext_alb_mtls_config == null
    error_message = "mTLS config should be null when open_to_all=true"
  }

  assert {
    condition     = !contains(keys(local.gateway_api_ext_alb_listener_configs[0]), "mutualAuthentication")
    error_message = "Default ext ALB listener config should not include mutualAuthentication when open_to_all=true"
  }
}

# =============================================================================
# Test: mTLS disabled when mtls_enabled=false
# =============================================================================
run "gateway_api_mtls_disabled_when_var_false" {
  command = plan

  variables {
    kubernetes_provider_enabled  = true
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_lb_name_prefix   = "test"
    mtls_enabled                 = false
  }

  assert {
    condition     = local._ext_alb_mtls_config == null
    error_message = "mTLS config should be null when mtls_enabled=false"
  }

  assert {
    condition     = !contains(keys(local.gateway_api_ext_alb_listener_configs[0]), "mutualAuthentication")
    error_message = "Default ext ALB listener config should not include mutualAuthentication when mtls_enabled=false"
  }
}

# =============================================================================
# Test: SSL policy derived from TLS listener version
# =============================================================================
run "gateway_api_ssl_policy_mapping" {
  command = plan

  assert {
    condition     = local.gateway_api_ssl_policies["1.3"] == "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
    error_message = "TLS 1.3 should map to ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
  }

  assert {
    condition     = local.gateway_api_ssl_policies["1.2"] == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    error_message = "TLS 1.2 should map to ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
  }
}

# =============================================================================
# Test: SG rule overrides are additive, not full replacement (INFRA-6980)
#
# Before this fix, providing any *_sg_rules override whose shape didn't exactly
# clone the module's own default caused "Inconsistent conditional result types"
# at plan time (var.X != null ? var.X : local.default, with differing tuple
# lengths/shapes). These tests both prove a real plan succeeds with a
# minimal, differently-shaped override, and that the defaults are preserved
# alongside it (additive semantics) rather than replaced.
# =============================================================================
run "gateway_api_external_nlb_sg_rules_additive" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_external_nlb_sg_rules = [
      {
        description = "allow tx-proxy direct access (Alchemy + testing)"
        port        = 443
        cidr_blocks = ["107.22.167.250/32", "44.223.208.168/32"]
      }
    ]
  }

  assert {
    condition     = length(local.gateway_api_external_nlb_sg_rules) == 5
    error_message = "Override should be appended to the 4 Cloudflare defaults, not replace them"
  }

  assert {
    condition     = contains([for r in local.gateway_api_external_nlb_sg_rules : r.description], "allow http from Cloudflare")
    error_message = "Cloudflare default rules must still be present after an override is supplied"
  }

  assert {
    condition     = contains([for r in local.gateway_api_external_nlb_sg_rules : r.description], "allow tx-proxy direct access (Alchemy + testing)")
    error_message = "Override rule must be present"
  }
}

run "gateway_api_internal_alb_sg_rules_additive" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    internal_cert_arn            = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    gateway_api_internal_alb_sg_rules = [
      {
        description     = "allow from peered VPC"
        port            = 8443
        security_groups = ["sg-0123456789abcdef0"]
      }
    ]
  }

  assert {
    condition     = length(local.gateway_api_internal_alb_sg_rules) == 3
    error_message = "Override should be appended to the default IPv4 and IPv6 internal-network rules, not replace them"
  }

  assert {
    condition     = contains([for r in local.gateway_api_internal_alb_sg_rules : r.description], "Allow HTTPS from all internal networks")
    error_message = "Default internal-network rule must still be present after an override is supplied"
  }
}

run "gateway_api_sg_rules_default_unchanged_when_unset" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
  }

  assert {
    condition     = length(local.gateway_api_external_nlb_sg_rules) == 4
    error_message = "With no override, only the 4 Cloudflare defaults should be present"
  }
}

# =============================================================================
# Test: explicit null override behaves the same as unset (nullable = false)
#
# Per Copilot review feedback on #149 - without nullable = false, a caller
# passing null explicitly (rather than omitting the argument) would bypass the
# default and break both the validation's `for` expression and concat().
# =============================================================================
run "gateway_api_sg_rules_explicit_null_same_as_unset" {
  command = plan

  variables {
    gateway_api_crds_enabled          = true
    gateway_api_external_enabled      = true
    gateway_api_external_nlb_sg_rules = null
  }

  assert {
    condition     = length(local.gateway_api_external_nlb_sg_rules) == 4
    error_message = "Explicit null override should be normalized to [] and behave like unset"
  }
}

run "gateway_api_internal_sg_rules_include_vpc_ipv6_cidr_associations" {
  command = plan

  assert {
    condition     = local.cluster_vpc_ipv6_cidr_blocks == tolist(["2600:1f14:abcd:1000::/56", "2600:1f14:abcd:2000::/56"])
    error_message = "Only active VPC IPv6 CIDR associations should be used in deterministic order"
  }

  assert {
    condition     = one([for rule in local.gateway_api_internal_alb_default_sg_rules : rule if rule.description == "Allow HTTPS from VPC (IPv6)"]).ipv6_cidr_blocks == local.cluster_vpc_ipv6_cidr_blocks
    error_message = "Internal ALB IPv6 rule should include every VPC IPv6 CIDR association"
  }

  assert {
    condition     = length([for rule in local.gateway_api_internal_nlb_default_sg_rules : rule if rule.description == "Allow HTTP from VPC (IPv6)" || rule.description == "Allow HTTPS from VPC (IPv6)"]) == 2 && alltrue([for rule in local.gateway_api_internal_nlb_default_sg_rules : rule.description == "Allow HTTP from VPC (IPv6)" || rule.description == "Allow HTTPS from VPC (IPv6)" ? rule.ipv6_cidr_blocks == local.cluster_vpc_ipv6_cidr_blocks : true])
    error_message = "Internal NLB IPv6 rules should include every VPC IPv6 CIDR association"
  }
}

run "gateway_api_internal_sg_rules_omit_ipv6_without_associations" {
  command = plan

  override_data {
    target = data.aws_vpc.cluster_vpc
    values = {
      id                           = "vpc-1234567890abcdef3"
      cidr_block                   = "10.0.0.0/16"
      ipv6_cidr_block_associations = []
    }
  }

  assert {
    condition     = length(local.cluster_vpc_ipv6_cidr_blocks) == 0 && length([for rule in local.gateway_api_internal_alb_default_sg_rules : rule if rule.ipv6_cidr_blocks != null]) == 0 && length([for rule in local.gateway_api_internal_nlb_default_sg_rules : rule if rule.ipv6_cidr_blocks != null]) == 0
    error_message = "Internal load balancer defaults should omit IPv6 rules when the VPC has no active IPv6 CIDR associations"
  }
}

run "gateway_api_alb_sg_rules_accept_ipv6_only_overrides" {
  command = plan

  variables {
    gateway_api_crds_enabled     = true
    gateway_api_external_enabled = true
    gateway_api_internal_enabled = true
    internal_cert_arn            = "arn:aws:acm:us-east-1:123412341234:certificate/aabbcc11-1312-abcd-qwer-1a2s3d4f5g6h"
    gateway_api_external_alb_sg_rules = [{
      description      = "Allow external IPv6 client"
      port             = 443
      ipv6_cidr_blocks = ["2001:db8:1234::/48"]
    }]
    gateway_api_internal_alb_sg_rules = [{
      description      = "Allow internal IPv6 client"
      port             = 443
      ipv6_cidr_blocks = ["2001:db8:5678::/48"]
    }]
  }

  assert {
    condition     = one([for rule in local.gateway_api_external_alb_sg_rules : rule if rule.description == "Allow external IPv6 client"]).ipv6_cidr_blocks == tolist(["2001:db8:1234::/48"]) && one([for rule in local.gateway_api_internal_alb_sg_rules : rule if rule.description == "Allow internal IPv6 client"]).ipv6_cidr_blocks == tolist(["2001:db8:5678::/48"])
    error_message = "Gateway API ALB security group overrides should accept IPv6-only CIDR sources"
  }
}

run "gateway_tls_and_hsts_defaults" {
  command = plan

  assert {
    condition = (
      local.gateway_api_ext_alb_listener_configs[0].sslPolicy == "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09" &&
      local.gateway_api_ext_nlb_listener_configs[0].sslPolicy == "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
    )
    error_message = "External listeners must preserve the TLS 1.3-only default with hybrid PQ support."
  }

  assert {
    condition = (
      local.gateway_api_int_alb_listener_configs[0].sslPolicy == "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09" &&
      local.gateway_api_int_nlb_listener_configs[0].sslPolicy == "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
    )
    error_message = "Internal listeners must preserve their TLS 1.3 minimum with PQ support."
  }

  assert {
    condition = (
      local.gateway_api_ext_alb_listener_configs[0].listenerAttributes[0].key == "routing.http.response.strict_transport_security.header_value" &&
      local.gateway_api_ext_alb_listener_configs[0].listenerAttributes[0].value == "max-age=31536000" &&
      !contains(keys(local.gateway_api_int_alb_listener_configs[0]), "listenerAttributes") &&
      !contains(keys(local.gateway_api_ext_nlb_listener_configs[0]), "listenerAttributes") &&
      !contains(keys(local.gateway_api_int_nlb_listener_configs[0]), "listenerAttributes")
    )
    error_message = "Only external ALBs should receive one-year HSTS by default."
  }
}

run "gateway_external_tls12_compatibility" {
  command = plan
  variables {
    external_tls_listener_version = "1.2"
  }
  assert {
    condition = (
      local.gateway_api_ext_alb_listener_configs[0].sslPolicy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09" &&
      local.gateway_api_ext_nlb_listener_configs[0].sslPolicy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    )
    error_message = "Explicit TLS 1.2 must allow TLS 1.2 and TLS 1.3 with PQ on both external listener types."
  }
}

run "gateway_hsts_custom" {
  command = plan
  variables {
    external_alb_hsts_header_value = "max-age=300"
  }
  assert {
    condition     = local.gateway_api_ext_alb_listener_configs[0].listenerAttributes[0].value == "max-age=300"
    error_message = "Custom HSTS must reach the listener configuration."
  }
}

run "gateway_hsts_disabled" {
  command = plan
  variables {
    external_alb_hsts_header_value = ""
  }
  assert {
    condition     = local.gateway_api_ext_alb_listener_configs[0].listenerAttributes[0].value == ""
    error_message = "Disabling HSTS must send an explicit empty value so the controller resets it."
  }
}

run "gateway_hsts_null_uses_default" {
  command = plan
  variables {
    external_alb_hsts_header_value = null
  }
  assert {
    condition     = local.gateway_api_ext_alb_listener_configs[0].listenerAttributes[0].value == "max-age=31536000"
    error_message = "Null must use the non-null HSTS default."
  }
}

run "gateway_listener_override_retains_control" {
  command = plan
  variables {
    gateway_api_ext_alb_listener_configs = [{
      protocolPort = "HTTPS:443"
      sslPolicy    = "ELBSecurityPolicy-TLS13-1-3-2021-06"
    }]
  }
  assert {
    condition = (
      local.gateway_api_ext_alb_listener_configs[0].sslPolicy == "ELBSecurityPolicy-TLS13-1-3-2021-06" &&
      !contains(keys(local.gateway_api_ext_alb_listener_configs[0]), "listenerAttributes")
    )
    error_message = "Full listener overrides must continue to replace defaults, including HSTS."
  }
}
