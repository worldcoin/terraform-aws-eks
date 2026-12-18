# eks-identity

This module create `pods identity` and `access entries` for EKS cluster based on information provided to module.

## Example

Base example how to use this module you can find below.

### Minimal

```hcl
module "test_selfservice_application_identity" {
  source = "git@github.com:worldcoin/terraform-aws-eks//modules/identity?ref=v4.x.x"

  application      = "test-selfservice-application"
  environment      = var.environment
  cluster_name     = module.eks.name
  service_accounts = ["test-selfservice-application"]
  namespace        = "test-selfservice-application"
}
```

Deployment access entries default to `NamespaceCreator` and
`gateway-deployers:<namespace>`. kube-ops binds the namespace-specific group
to the Gateway API role in the configured namespace. Verify that binding on
the target cluster before retiring any existing Gateway grants.

Set `pod_identity_enabled = false` for an application that needs deployment
access only. Keep the application name in `service_accounts` to key its EKS
access entry and namespace-scoped policy association.

Set `deployment_kubernetes_groups` to replace the default list, or `[]` to use
only the EKS access policy. When replacing the default, provision the required
namespace-creation and Gateway bindings before deployment.
When using the main EKS module, set its `namespace_creator_groups` to the same
dedicated groups. That module owns the binding and Kubernetes provider; this
identity module continues to require only the AWS provider.
This setting does not change Pod Identity associations or the namespace-scoped
EKS admin policy.
