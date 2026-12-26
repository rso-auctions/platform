# Terraform: Azure resources for photos

Everything in Azure that photos of items need, in its own resource group. The AKS cluster was made by hand earlier and
is not managed here.

> Status: applied on 2026-12-26 (`rso-photos-rg`, francecentral).

| Module | Creates |
| --- | --- |
| [`storage`](modules/storage) | storage account with the private containers `photos`, `photo-versions` and `function-packages` |
| [`thumbnail-function`](modules/thumbnail-function) | function app on the Flex Consumption plan, its identity and roles, Application Insights, the Event Grid subscription for new photos |
| [`content-safety`](modules/content-safety) | Azure AI Content Safety, for checking photos of submitted items |

Applying takes two rounds. Event Grid checks the function's endpoint when it subscribes, so the code has to be there:

```shell
az login
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
terraform init
terraform plan -out photos.tfplan
terraform apply photos.tfplan
# wait about 10 minutes until the function's roles take effect, then
# deploy the code of thumbnail-function to the app named by: terraform output -raw thumbnail_function_name
echo 'thumbnail_function_deployed = true' > photos.auto.tfvars
terraform apply
```

- `plan` already registers the services listed in [`versions.tf`](versions.tf) in the subscription.
- If the deployment answers 403, the roles have not taken effect yet: try again later.
- Keep `photos.auto.tfvars` (not in Git): without it the next apply removes the subscription.
- Give catalog-service the connection string only after the second apply. Event Grid does not report earlier uploads,
  so photos from before would stay without sizes.
- The provider `azurerm` always writes a setting `AzureWebJobsStorage` that stops the function
  ([#33211](https://github.com/hashicorp/terraform-provider-azurerm/issues/33211)), so the provider `azapi` writes the
  settings once more without it ([`main.tf`](modules/thumbnail-function/main.tf)).

**The function's code** is built and deployed from the repository
[thumbnail-function](https://github.com/rso-auctions/thumbnail-function#development).

**catalog-service on AKS** reads the connection string from the Secret `photos-storage`, in both namespaces:

```shell
for ns in rso tenant-premium; do
  terraform output -raw photos_connection_string | kubectl create secret generic photos-storage \
    --from-file=connection-string=/dev/stdin --dry-run=client -o yaml | kubectl apply -f - -n $ns --context rso-cluster
done
```

The same with the address and the key of Content Safety. Without this Secret the pods run, photos are just not checked:

```shell
for ns in rso tenant-premium; do
  kubectl create secret generic content-safety --dry-run=client -o yaml \
    --from-literal=endpoint="$(terraform output -raw content_safety_endpoint)" \
    --from-file=key=<(terraform output -raw content_safety_key) | kubectl apply -f - -n $ns --context rso-cluster
done
```

Pods read both Secrets only when they start. After creating or changing one, restart catalog-service:

```shell
for ns in rso tenant-premium; do kubectl rollout restart deploy/catalog-service -n $ns --context rso-cluster; done
```

`terraform test` runs without Azure, against a mock of the provider. `terraform destroy` removes the resource group with
all photos in it. After it, delete `photos.auto.tfvars` before applying again, then repeat both rounds and both
Secrets.

**State** is a local file (`terraform.tfstate`) and holds keys in plain text, so it is not in Git. With more than one
person it belongs in a storage container (backend `azurerm`), which also locks it.
