mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }
}

variables {
  application      = "di-migration-tee"
  environment      = "dev"
  cluster_name     = "tee-dev-eu-central-1"
  namespace        = "di-migration-tee"
  service_accounts = ["di-migration-tee"]
}

run "namespace_scoped_deploy_access" {
  command = plan

  module {
    source = "./modules/identity"
  }

  assert {
    condition = (
      aws_eks_access_entry.this["di-migration-tee"].cluster_name == "tee-dev-eu-central-1" &&
      aws_eks_access_entry.this["di-migration-tee"].principal_arn == "arn:aws:iam::123456789012:role/oidc/github-deploy-di-migration-tee" &&
      aws_eks_access_entry.this["di-migration-tee"].type == "STANDARD" &&
      aws_eks_access_entry.this["di-migration-tee"].kubernetes_groups == toset(["NamespaceCreator", "gateway-deployers:di-migration-tee"])
    )
    error_message = "The deploy access entry must use the namespace creation and namespace-specific Gateway groups."
  }

  assert {
    condition = (
      aws_eks_access_policy_association.this["di-migration-tee"].cluster_name == "tee-dev-eu-central-1" &&
      aws_eks_access_policy_association.this["di-migration-tee"].principal_arn == "arn:aws:iam::123456789012:role/oidc/github-deploy-di-migration-tee" &&
      aws_eks_access_policy_association.this["di-migration-tee"].policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSAdminPolicy" &&
      aws_eks_access_policy_association.this["di-migration-tee"].access_scope[0].type == "namespace" &&
      aws_eks_access_policy_association.this["di-migration-tee"].access_scope[0].namespaces == toset(["di-migration-tee"])
    )
    error_message = "The policy association must grant only namespace-scoped admin access to the deploy principal."
  }

  assert {
    condition = (
      aws_eks_pod_identity_association.this["di-migration-tee"].cluster_name == "tee-dev-eu-central-1" &&
      aws_eks_pod_identity_association.this["di-migration-tee"].namespace == "di-migration-tee" &&
      aws_eks_pod_identity_association.this["di-migration-tee"].service_account == "di-migration-tee" &&
      aws_eks_pod_identity_association.this["di-migration-tee"].role_arn == "arn:aws:iam::123456789012:role/di-migration-tee-dev"
    )
    error_message = "Pod Identity must retain its service account, namespace and workload role."
  }
}

run "deploy_only_identity" {
  command = plan

  module {
    source = "./modules/identity"
  }

  variables {
    pod_identity_enabled = false
  }

  assert {
    condition = (
      length(aws_eks_pod_identity_association.this) == 0 &&
      aws_eks_access_entry.this["di-migration-tee"].kubernetes_groups == toset(["NamespaceCreator", "gateway-deployers:di-migration-tee"]) &&
      aws_eks_access_policy_association.this["di-migration-tee"].principal_arn == aws_eks_access_entry.this["di-migration-tee"].principal_arn &&
      aws_eks_access_policy_association.this["di-migration-tee"].access_scope[0].namespaces == toset(["di-migration-tee"])
    )
    error_message = "Deploy-only identity must retain namespace-scoped deploy access without a Pod Identity association."
  }
}

run "null_pod_identity_enabled" {
  command = plan

  module {
    source = "./modules/identity"
  }

  variables {
    pod_identity_enabled = null
  }

  assert {
    condition     = length(aws_eks_pod_identity_association.this) == 1
    error_message = "A null Pod Identity setting must retain the default association."
  }
}

run "eusc_namespace_scoped_deploy_access" {
  command = plan

  module {
    source = "./modules/identity"
  }

  override_data {
    target = data.aws_partition.current
    values = { partition = "aws-eusc" }
  }

  assert {
    condition = (
      aws_eks_access_entry.this["di-migration-tee"].principal_arn == "arn:aws-eusc:iam::123456789012:role/oidc/github-deploy-di-migration-tee" &&
      aws_eks_access_policy_association.this["di-migration-tee"].policy_arn == "arn:aws-eusc:eks::aws:cluster-access-policy/AmazonEKSAdminPolicy" &&
      aws_eks_pod_identity_association.this["di-migration-tee"].role_arn == "arn:aws-eusc:iam::123456789012:role/di-migration-tee-dev"
    )
    error_message = "Identity access and Pod Identity must use EUSC ARNs without changing namespace scope."
  }
}

run "empty_service_accounts" {
  command = plan

  module {
    source = "./modules/identity"
  }

  variables {
    service_accounts = []
  }

  assert {
    condition = (
      length(aws_eks_access_entry.this) == 0 &&
      length(aws_eks_access_policy_association.this) == 0 &&
      length(aws_eks_pod_identity_association.this) == 0
    )
    error_message = "No service accounts must produce no access entries, policies or Pod Identity associations."
  }
}

run "custom_deployment_groups" {
  command = plan

  module {
    source = "./modules/identity"
  }

  variables {
    deployment_kubernetes_groups = ["otto-namespace-creators"]
  }

  assert {
    condition = (
      aws_eks_access_entry.this["di-migration-tee"].kubernetes_groups == toset(["otto-namespace-creators"]) &&
      aws_eks_access_entry.this["di-migration-tee"].principal_arn == "arn:aws:iam::123456789012:role/oidc/github-deploy-di-migration-tee" &&
      aws_eks_access_policy_association.this["di-migration-tee"].access_scope[0].namespaces == toset(["di-migration-tee"]) &&
      aws_eks_pod_identity_association.this["di-migration-tee"].role_arn == "arn:aws:iam::123456789012:role/di-migration-tee-dev"
    )
    error_message = "Custom groups must replace NamespaceCreator without changing the principal, application scope or Pod Identity role."
  }
}

run "no_deployment_groups" {
  command = plan

  module {
    source = "./modules/identity"
  }

  variables {
    deployment_kubernetes_groups = []
  }

  assert {
    condition = (
      length(aws_eks_access_entry.this["di-migration-tee"].kubernetes_groups) == 0 &&
      length(aws_eks_access_policy_association.this) == 1 &&
      length(aws_eks_pod_identity_association.this) == 1
    )
    error_message = "Removing group grants must preserve the access policy and Pod Identity."
  }
}

run "null_deployment_groups" {
  command = plan

  module {
    source = "./modules/identity"
  }

  variables {
    namespace                    = "application-runtime"
    deployment_kubernetes_groups = null
  }

  assert {
    condition = (
      aws_eks_access_entry.this["di-migration-tee"].kubernetes_groups == toset(["NamespaceCreator", "gateway-deployers:application-runtime"]) &&
      aws_eks_access_policy_association.this["di-migration-tee"].access_scope[0].namespaces == toset(["application-runtime"])
    )
    error_message = "The default Gateway group and EKS access policy must use the configured namespace, even when it differs from the app name."
  }
}
