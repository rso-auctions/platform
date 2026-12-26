# 6 Cevovod CI/CD

## Kako je narejeno

GitHub Actions, po ena datoteka na repozitorij:
[catalog-service](https://github.com/rso-auctions/catalog-service/blob/dev/.github/workflows/ci.yml),
[auction-service](https://github.com/rso-auctions/auction-service/blob/dev/.github/workflows/ci.yml),
[auction-web](https://github.com/rso-auctions/auction-web/blob/dev/.github/workflows/ci.yml),
[contracts](https://github.com/rso-auctions/contracts/blob/main/.github/workflows/ci.yml).

Kaj se zgodi po `git push`:

1. **Build and test.** `./mvnw verify` prevede storitev in požene vse teste. Testi uporabljajo pravi PostgreSQL in
   pravi NATS v vsebnikih, ne nadomestkov v pomnilniku. Pri vmesniku so tu `lint`, testi in produkcijska gradnja.
2. **Build and push image.** Samo na `dev` in `main` in samo, če je prvi korak uspel. Slika vsebuje natanko tiste
   prevedene datoteke, ki so jih testi preverili (prenesejo se kot artefakt), in gre v GitHub Container Registry z
   oznako celotnega SHA commita.
3. **Deploy to AKS.** Samo na `main`. `helm upgrade --install` namesti sliko z oznako tega commita, počaka, da so novi
   podi pripravljeni (readiness), in se ob neuspehu v 6 minutah vrne na prejšnjo različico. Nato isto naredi za kopijo
   premium najemnika.

| Dogodek | Testi | Slika | Namestitev |
| --- | --- | --- | --- |
| pull request | da | ne | ne |
| potisk v `dev` | da | da | ne |
| potisk v `main` | da | da | da |

## Odločitve

- **Brez shranjenih skrivnosti.** V Azure se cevovod prijavi z OIDC: GitHub izda kratkotrajen žeton, Azure pa zaupa
  samo žetonom točno tega repozitorija in okolja `prod`, ki je omejeno na vejo `main`. V GitHubu zato ni ne gesla ne
  kubeconfiga, ki bi lahko ušel. Za sliko zadošča `GITHUB_TOKEN` zagona.
- **Oznaka je SHA, ne `latest`.** Za vsak pod se ve, iz katerega commita je, vrnitev nazaj pa pomeni staro oznako.
  Chart brez oznake odpove.
- **Ugasnjena gruča ni napaka.** Gruča zaradi kreditov večinoma stoji. Cevovod to preveri, namestitev preskoči z
  opozorilom in ostane zelen. Ko gruča teče, se namestitev požene znova z *Re-run jobs*, brez nove gradnje.
- **Ena namestitev naenkrat.** Na `main` se zagon nikoli ne prekine na pol poti, novejši počaka. Na `dev` novejši
  potisk prekine starejšega, ker je zanimiv samo zadnji.

## Kako se preveri

- Zavihek *Actions* v vsakem repozitoriju, na primer
  [catalog-service](https://github.com/rso-auctions/catalog-service/actions).
- Demo: majhna sprememba na `main`, opazovanje treh korakov, nato
  `kubectl get deploy catalog-service -n rso -o jsonpath='{.spec.template.spec.containers[0].image}'` pokaže SHA
  commita.
- Cevovodi vseh treh repozitorijev so 26. 12. 2026 na AKS namestili trenutno različico, obe storitvi tudi za najemnika
  `premium` (poglavje [8](08-oblak.md)).

## Omejitve

Repozitorij platform nima cevovoda: baze, NATS, Keycloak in gateway se nameščajo redko in ročno s Helmom po
navodilih v README, ker napačna sprememba tam prizadene vse storitve.
