# AKS GitOps platform

[![CI](https://github.com/anilkumardvr/aks-gitops-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/anilkumardvr/aks-gitops-platform/actions/workflows/ci.yml)

A small reference platform: **Terraform** builds a locked-down AKS cluster, **Helm** packages the workload, and **Argo CD** deploys it from Git. Every push is tested in GitHub Actions, including a real Argo CD deployment to a throwaway Kubernetes cluster.

## How a change ships

1. A pull request runs every check below.
2. Merging to `main` makes Argo CD update **dev** automatically.
3. **Prod** shows the same change as pending until someone syncs it.

## What CI proves

| Check | How |
|:---|:---|
| Terraform is valid and keeps its guarantees | `terraform test` with a mocked Azure provider, so it needs no login and costs nothing |
| No unreviewed security findings | Checkov, with a written reason for [every skipped rule](.checkov.yaml) |
| The chart renders valid Kubernetes objects | `helm lint` and strict kubeconform checks for dev and prod |
| GitOps works end to end | Argo CD on a kind cluster deploys the commit, the app answers, and a deleted Service comes back by itself |

CI does not create anything in Azure. The Terraform is checked against the provider's schema and a mocked plan, so review `terraform plan` before you apply it to a real subscription.

## Design choices

- **No stored secrets.** Pods reach Key Vault through Workload Identity. The trust is tied to one service account in one namespace, and a test checks that prod's matches the chart.
- **No shared admin login.** Local cluster accounts and the registry admin user are off. Access goes through Entra ID groups.
- **Closed by default.** The API server and Key Vault accept only listed IP ranges, and `0.0.0.0/0` is rejected. The app's network policy blocks callers from namespaces that aren't listed.
- **Dev is cheap, prod is resilient.** Dev uses the free control plane and starts with one node per pool. Prod spreads both pools across three zones.
- **Prod waits for a person.** Dev syncs on every merge. Prod shows the difference in Argo CD until someone syncs it.
- **System and app nodes are separate,** so a busy workload can't starve cluster services.

## Layout

```
terraform/   AKS, network, registry, Key Vault, identities and tests
charts/web/  Helm chart with dev and prod values
argocd/      Argo CD project and one application per environment
.github/     CI pipeline
```

The sample workload is [podinfo](https://github.com/stefanprodan/podinfo), a small open-source web app made for testing Kubernetes.

## Try it locally, free

You need Docker, kind and kubectl.

```bash
kind create cluster --name gitops
kubectl create namespace argocd
kubectl apply -n argocd --server-side -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml
kubectl wait -n argocd --for=condition=Available deployment --all --timeout=300s
kubectl apply -f argocd/project.yaml -f argocd/web-dev.yaml
kubectl get applications -n argocd --watch
```

Once `web-dev` is synced, run `kubectl port-forward -n web-dev service/web 8080:80` and open http://localhost:8080. Remove everything with `kind delete cluster --name gitops`.

## Deploy to Azure

This creates billable resources. Run `terraform destroy` when you finish.

```bash
cd terraform
cp dev.example.tfvars dev.tfvars   # fill in your own IDs and IP range
terraform init
terraform plan -var-file=dev.tfvars -out=dev.tfplan
terraform apply dev.tfplan
```

Each environment gets its own cluster. Run the `get_credentials` output, install Argo CD as above, then apply `argocd/project.yaml` and that environment's application. To give the app Key Vault access, set `serviceAccount.clientId` in its values file to the `web_identity_client_id` output.

State is local by default. For a team, add an [azurerm backend](https://developer.hashicorp.com/terraform/language/backend/azurerm) first.

Built by Anil Kumar Devandla.
