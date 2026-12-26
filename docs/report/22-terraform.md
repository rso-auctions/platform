# 22 Infrastruktura kot koda (Terraform)

## Kaj je opisano

Terraform opiše vire v Azure, ki jih potrebujejo fotografije predmetov
([`platform/terraform`](https://github.com/rso-auctions/platform/tree/dev/terraform)). Namesto klikanja po portalu je
zapisano, kaj naj obstaja, Terraform pa ugotovi, kaj mora ustvariti, spremeniti ali odstraniti.

| Modul | Kaj ustvari |
| --- | --- |
| [`storage`](https://github.com/rso-auctions/platform/tree/dev/terraform/modules/storage) | shrambo za fotografije s tremi zasebnimi vsebniki |
| [`thumbnail-function`](https://github.com/rso-auctions/platform/tree/dev/terraform/modules/thumbnail-function) | funkcijo iz poglavja [16](16-serverless.md): načrt Flex Consumption, identiteto s pravicami, Application Insights in naročnino Event Grid |
| [`content-safety`](https://github.com/rso-auctions/platform/tree/dev/terraform/modules/content-safety) | Azure AI Content Safety za preverjanje fotografij (ustvarjen, storitev ga še ne uporablja) |

Moduli se med seboj ne poznajo. Glavna datoteka jih poveže: naslov shrambe, ki ga vrne prvi, poda drugemu.

## Odločitve

- **Svoja skupina virov.** `terraform destroy` pobriše samo to skupino in se gruče AKS ne more dotakniti.
- **Brez ključev v nastavitvah funkcije.** Funkcija se v shrambo prijavi s svojo identiteto (managed identity),
  Terraform ji dodeli vlogi za datoteke in vrste.
- **Zgornja meja stroška.** Največ 5 instanc funkcije, največ 0,5 GB dnevnikov na dan, brezplačni nivo Content Safety.
- **Vsebniki ne morejo postati javni.** Shramba to prepove, ker izvirniki lahko vsebujejo kraj posnetka.
- **Dva ponudnika za eno aplikacijo.** Ponudnik je vtičnik, prek katerega Terraform upravlja Azure. `azurerm`
  funkciji vedno doda nastavitev, zaradi katere se ta ne zažene (znana napaka). Zato po vsaki spremembi funkcije
  Microsoftov ponudnik `azapi` še enkrat zapiše vse nastavitve, brez sporne.
- **Naročnina samo na izvirnike.** Če bi Event Grid javljal tudi izdelane slike, bi funkcija sprožala sama sebe.

## Potek

1. `terraform plan` pokaže, kaj se bo spremenilo.
2. `terraform apply` ustvari vire.
3. Ko pravice funkcije začnejo veljati (do 10 minut), se vanjo naloži koda.
4. Drugi `terraform apply`, zdaj s `thumbnail_function_deployed=true`, doda naročnino Event Grid. Ta ob prijavi
   preveri, ali se funkcija odzove, zato koda takrat že mora biti tam.

## Kako se preveri

`terraform validate` preveri zapis. `terraform test` z nadomestkom ponudnika, torej brez Azure, preveri, da naročnine
pred kodo ni, da velja samo za izvirnike in kliče pravo funkcijo, da ima funkcija natanko dve vlogi in nobenega ključa
shrambe ter da Terraform zavrne regijo brez preverjanja slik.

26. 12. 2026 smo po tem opisu ustvarili vire v Azure:

| Korak | Izid |
| --- | --- |
| prvi `plan` | 14 novih virov, nič spremenjenih ali izbrisanih |
| prvi `apply` | vseh 14 virov v 2 min 39 s |
| drugi `apply`, po namestitvi kode | naročnina Event Grid ustvarjena |
| naslednji `plan` | brez sprememb: stanje v Azure je enako zapisanemu |

Drugi `apply` prvič ni uspel, ker funkcija na preverjanje Event Grid ni odgovorila. Vzrok je bila nastavitev iz
razdelka o odločitvah. Zapis nastavitev z `azapi` smo dodali šele takrat, zato prvi `plan` zdaj našteje 15 virov. Testi z nadomestkom ponudnika tega niso mogli pokazati, zato je bil pravi preizkus nujen.

## Omejitve

- Gruča AKS je bila ustvarjena ročno in je Terraform ne upravlja.
- Stanje je lokalna datoteka in vsebuje ključe v berljivi obliki, zato ni v Gitu. Za delo v skupini bi moralo biti v
  skupni shrambi z zaklepanjem.
- Kodo funkcije naložimo z ukazom, ne s Terraformom in še ne s cevovodom.
