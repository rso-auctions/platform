# Terraform: Azure resources for photos

Everything in Azure that photos of items need, in its own resource group. The AKS cluster was made by hand earlier and
is not managed here.

> Status: `validate` and the tests pass. Nothing has been applied to Azure yet.

| Module | Creates |
| --- | --- |
| [`storage`](modules/storage) | storage account with the private containers `photos`, `photo-versions` and `function-packages` |
| [`thumbnail-function`](modules/thumbnail-function) | function app on the Flex Consumption plan, its identity and roles, Application Insights, the Event Grid subscription for new photos |
| [`content-safety`](modules/content-safety) | Azure AI Content Safety, for checking photos |

Applying takes two rounds. Event Grid checks the function's endpoint when it subscribes, so the code has to be there:

```shell
az login
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
terraform init
terraform plan -out photos.tfplan
terraform apply photos.tfplan
# deploy the code of thumbnail-function to the app named by: terraform output -raw thumbnail_function_name
terraform apply -var thumbnail_function_deployed=true
```

Keep that variable `true` from then on; without it the next apply removes the subscription.

`terraform test` runs without Azure, against a mock of the provider. `terraform destroy` removes the resource group with
all photos in it.

**State** is a local file (`terraform.tfstate`) and holds keys in plain text, so it is not in Git. With more than one
person it belongs into a storage container (backend `azurerm`), which also locks it.
