locals {
  gateway_api_ssl_policies = {
    "1.3" = "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
    "1.2" = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
  }

  _gateway_api_crd_docs = [
    for doc in split("\n---", file("${path.module}/manifests/crds-gateway-api.yaml")) :
    { for k, v in yamldecode(doc) : k => v if k != "status" }
    if can(yamldecode(doc).metadata.name)
  ]

  _aws_lbc_crd_docs = [
    for doc in split("\n---", file("${path.module}/manifests/crds-aws-lbc.yaml")) :
    { for k, v in yamldecode(doc) : k => v if k != "status" }
    if can(yamldecode(doc).metadata.name)
  ]

  gateway_api_crds = {
    for crd in concat(local._gateway_api_crd_docs, local._aws_lbc_crd_docs) :
    format("%s/%s", crd.kind, crd.metadata.name) => crd
  }

  # All LoadBalancerConfiguration CRD attributes with null defaults.
  # Used by merge() to satisfy the kubernetes_manifest provider's requirement
  # that all CRD attributes are present in the object (even optional ones).
  # Values are null so they get stripped by the `if v != null` filter below,
  # avoiding drift on clusters that don't set these attributes.
  _listener_config_defaults = {
    alpnPolicy            = null
    sslPolicy             = null
    defaultCertificate    = null
    certificates          = null
    listenerAttributes    = null
    mutualAuthentication  = null
    quicEnabled           = null
    targetGroupStickiness = null
  }

  _ext_alb_mtls_config = (
    var.gateway_api_external_enabled && !var.open_to_all && var.mtls_enabled
    ) ? {
    mode       = "verify"
    trustStore = module.gateway_api_external_alb[local.gateway_api_external_alb_name].trust_store_arn
  } : null

  _default_ext_alb_listener_configs = [{
    protocolPort         = "HTTPS:443"
    alpnPolicy           = "None"
    sslPolicy            = local.gateway_api_ssl_policies[var.external_tls_listener_version]
    defaultCertificate   = local.effective_external_cert_arn
    certificates         = length(var.gateway_api_ext_alb_extra_certificates) > 0 ? var.gateway_api_ext_alb_extra_certificates : null
    mutualAuthentication = local._ext_alb_mtls_config
    listenerAttributes = [{
      key   = "routing.http.response.strict_transport_security.header_value"
      value = var.external_alb_hsts_header_value
    }]
  }]

  _default_ext_nlb_listener_configs = [{
    protocolPort       = "TLS:443"
    alpnPolicy         = "None"
    sslPolicy          = local.gateway_api_ssl_policies[var.external_tls_listener_version]
    defaultCertificate = local.effective_external_cert_arn
  }]

  _default_int_alb_listener_configs = [{
    protocolPort       = "HTTPS:443"
    alpnPolicy         = "None"
    sslPolicy          = local.gateway_api_ssl_policies[var.internal_tls_listener_version]
    defaultCertificate = local.effective_internal_cert_arn
    certificates       = length(var.gateway_api_int_alb_extra_certificates) > 0 ? var.gateway_api_int_alb_extra_certificates : null
  }]

  _default_int_nlb_listener_configs = [{
    protocolPort       = "TLS:443"
    alpnPolicy         = "None"
    sslPolicy          = local.gateway_api_ssl_policies[var.internal_tls_listener_version]
    defaultCertificate = local.effective_internal_cert_arn
  }]

  # Resolve listener configs: use override if provided, otherwise per-LB defaults.
  # Each element is pre-merged with _listener_config_defaults so both ternary branches
  # share one object type (coalesce/ternary require it), which lets callers pass partial
  # overrides. The final `if v != null` strips null keys so only set fields reach the
  # manifest, preventing drift on clusters using defaults.
  gateway_api_ext_alb_listener_configs = [for cfg in(var.gateway_api_ext_alb_listener_configs != null ? [for c in var.gateway_api_ext_alb_listener_configs : merge(local._listener_config_defaults, c)] : [for c in local._default_ext_alb_listener_configs : merge(local._listener_config_defaults, c)]) : { for k, v in cfg : k => v if v != null }]
  gateway_api_ext_nlb_listener_configs = [for cfg in(var.gateway_api_ext_nlb_listener_configs != null ? [for c in var.gateway_api_ext_nlb_listener_configs : merge(local._listener_config_defaults, c)] : [for c in local._default_ext_nlb_listener_configs : merge(local._listener_config_defaults, c)]) : { for k, v in cfg : k => v if v != null }]
  gateway_api_int_alb_listener_configs = [for cfg in(var.gateway_api_int_alb_listener_configs != null ? [for c in var.gateway_api_int_alb_listener_configs : merge(local._listener_config_defaults, c)] : [for c in local._default_int_alb_listener_configs : merge(local._listener_config_defaults, c)]) : { for k, v in cfg : k => v if v != null }]
  gateway_api_int_nlb_listener_configs = [for cfg in(var.gateway_api_int_nlb_listener_configs != null ? [for c in var.gateway_api_int_nlb_listener_configs : merge(local._listener_config_defaults, c)] : [for c in local._default_int_nlb_listener_configs : merge(local._listener_config_defaults, c)]) : { for k, v in cfg : k => v if v != null }]
}

# CRDs: Gateway API (v1.5.1) + AWS LBC Gateway CRDs (v3.2.1)
#
# source files in manifests/:
# - crds-gateway-api.yaml = https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.5.1/experimental-install.yaml
# - crds-aws-lbc.yaml     = https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v3.2.1/config/crd/gateway/gateway-crds.yaml
resource "kubernetes_manifest" "gateway_api_crds" {
  for_each = {
    for k, v in local.gateway_api_crds : k => v
    if var.kubernetes_provider_enabled && var.gateway_api_crds_enabled && !var.gateway_api_helm_enabled
  }
  manifest = each.value

  computed_fields = ["spec.conversion", "spec.versions"]

  field_manager {
    force_conflicts = true
  }
}

resource "kubernetes_manifest" "gateway_class_alb" {
  count = local.gateway_api_crds_ready ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gateway_class_alb
}

resource "kubernetes_manifest" "gateway_class_nlb" {
  count = local.gateway_api_crds_ready ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gateway_class_nlb
}

resource "kubernetes_manifest" "gw_ext_alb_config" {
  count = local.gateway_api_crds_ready && var.gateway_api_external_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_ext_alb_config
}

resource "kubernetes_manifest" "gw_ext_alb" {
  count = local.gateway_api_crds_ready && var.gateway_api_external_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_ext_alb
}

resource "kubernetes_manifest" "gw_ext_nlb_config" {
  count = local.gateway_api_crds_ready && var.gateway_api_external_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_ext_nlb_config
}

resource "kubernetes_manifest" "gw_ext_nlb" {
  count = local.gateway_api_crds_ready && var.gateway_api_external_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_ext_nlb
}

resource "kubernetes_manifest" "gw_int_alb_config" {
  count = local.gateway_api_crds_ready && var.gateway_api_internal_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_int_alb_config
}

resource "kubernetes_manifest" "gw_int_alb" {
  count = local.gateway_api_crds_ready && var.gateway_api_internal_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_int_alb
}

resource "kubernetes_manifest" "gw_int_nlb_config" {
  count = local.gateway_api_crds_ready && var.gateway_api_internal_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_int_nlb_config
}

resource "kubernetes_manifest" "gw_int_nlb" {
  count = local.gateway_api_crds_ready && var.gateway_api_internal_enabled ? 1 : 0

  field_manager {
    force_conflicts = true
  }


  manifest = local.manifest_gw_int_nlb
}

locals {
  manifest_gateway_class_alb = {
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "GatewayClass"
    metadata = {
      name = "aws-alb"
    }
    spec = {
      controllerName = "gateway.k8s.aws/alb"
    }
  }

  manifest_gateway_class_nlb = {
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "GatewayClass"
    metadata = {
      name = "aws-nlb"
    }
    spec = {
      controllerName = "gateway.k8s.aws/nlb"
    }
  }

  manifest_gw_ext_alb_config = var.gateway_api_external_enabled ? {
    apiVersion = "gateway.k8s.aws/v1beta1"
    kind       = "LoadBalancerConfiguration"
    metadata = {
      name      = local.gateway_api_external_alb_name
      namespace = "kube-system"
    }
    spec = {
      loadBalancerName                = format("%s-%s", local.gateway_api_lb_name_prefix, local.gateway_api_external_alb_name)
      scheme                          = "internet-facing"
      securityGroups                  = [for _, id in module.gateway_api_external_alb[local.gateway_api_external_alb_name].sg_ids : id if id != null]
      manageBackendSecurityGroupRules = false
      listenerConfigurations          = local.gateway_api_ext_alb_listener_configs
    }
  } : null

  manifest_gw_ext_alb = var.gateway_api_external_enabled ? {
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name      = local.gateway_api_external_alb_name
      namespace = "kube-system"
    }
    spec = {
      gatewayClassName = "aws-alb"
      infrastructure = {
        parametersRef = {
          group = "gateway.k8s.aws"
          kind  = "LoadBalancerConfiguration"
          name  = local.gateway_api_external_alb_name
        }
      }
      listeners = var.gateway_api_ext_alb_listeners
    }
  } : null

  manifest_gw_ext_nlb_config = var.gateway_api_external_enabled ? {
    apiVersion = "gateway.k8s.aws/v1beta1"
    kind       = "LoadBalancerConfiguration"
    metadata = {
      name      = local.gateway_api_external_nlb_name
      namespace = "kube-system"
    }
    spec = {
      loadBalancerName                = format("%s-%s", local.gateway_api_lb_name_prefix, local.gateway_api_external_nlb_name)
      scheme                          = "internet-facing"
      securityGroups                  = [module.gateway_api_external_nlb[local.gateway_api_external_nlb_name].sg_nlb_id]
      manageBackendSecurityGroupRules = false
      listenerConfigurations          = local.gateway_api_ext_nlb_listener_configs
    }
  } : null

  manifest_gw_ext_nlb = var.gateway_api_external_enabled ? {
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name      = local.gateway_api_external_nlb_name
      namespace = "kube-system"
    }
    spec = {
      gatewayClassName = "aws-nlb"
      infrastructure = {
        parametersRef = {
          group = "gateway.k8s.aws"
          kind  = "LoadBalancerConfiguration"
          name  = local.gateway_api_external_nlb_name
        }
      }
      listeners = var.gateway_api_ext_nlb_listeners
    }
  } : null

  manifest_gw_int_alb_config = var.gateway_api_internal_enabled ? {
    apiVersion = "gateway.k8s.aws/v1beta1"
    kind       = "LoadBalancerConfiguration"
    metadata = {
      name      = local.gateway_api_internal_alb_name
      namespace = "kube-system"
    }
    spec = {
      loadBalancerName                = format("%s-%s", local.gateway_api_lb_name_prefix, local.gateway_api_internal_alb_name)
      scheme                          = "internal"
      securityGroups                  = [for _, id in module.gateway_api_internal_alb[local.gateway_api_internal_alb_name].sg_ids : id if id != null]
      manageBackendSecurityGroupRules = false
      listenerConfigurations          = local.gateway_api_int_alb_listener_configs
    }
  } : null

  manifest_gw_int_alb = var.gateway_api_internal_enabled ? {
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name      = local.gateway_api_internal_alb_name
      namespace = "kube-system"
    }
    spec = {
      gatewayClassName = "aws-alb"
      infrastructure = {
        parametersRef = {
          group = "gateway.k8s.aws"
          kind  = "LoadBalancerConfiguration"
          name  = local.gateway_api_internal_alb_name
        }
      }
      listeners = var.gateway_api_int_alb_listeners
    }
  } : null

  manifest_gw_int_nlb_config = var.gateway_api_internal_enabled ? {
    apiVersion = "gateway.k8s.aws/v1beta1"
    kind       = "LoadBalancerConfiguration"
    metadata = {
      name      = local.gateway_api_internal_nlb_name
      namespace = "kube-system"
    }
    spec = {
      loadBalancerName                = format("%s-%s", local.gateway_api_lb_name_prefix, local.gateway_api_internal_nlb_name)
      scheme                          = "internal"
      securityGroups                  = [module.gateway_api_internal_nlb[local.gateway_api_internal_nlb_name].sg_nlb_id]
      manageBackendSecurityGroupRules = false
      listenerConfigurations          = local.gateway_api_int_nlb_listener_configs
    }
  } : null

  manifest_gw_int_nlb = var.gateway_api_internal_enabled ? {
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name      = local.gateway_api_internal_nlb_name
      namespace = "kube-system"
    }
    spec = {
      gatewayClassName = "aws-nlb"
      infrastructure = {
        parametersRef = {
          group = "gateway.k8s.aws"
          kind  = "LoadBalancerConfiguration"
          name  = local.gateway_api_internal_nlb_name
        }
      }
      listeners = var.gateway_api_int_nlb_listeners
    }
  } : null
}
