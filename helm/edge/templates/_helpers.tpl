{{/* Labels on every resource. */}}
{{- define "edge.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: gateway
app.kubernetes.io/part-of: rso-auctions
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{/* The public base domain, e.g. auctions.example.me: Keycloak lives on it, tenants on <tenant>.<baseDomain>. */}}
{{- define "edge.baseDomain" -}}
{{- required "baseDomain is required" .Values.baseDomain -}}
{{- end -}}

{{/* The listener the app's routes attach to: https with TLS, otherwise http. */}}
{{- define "edge.parentRef" -}}
- name: {{ .Release.Name }}
  sectionName: {{ ternary "https" "http" .Values.tls.enabled }}
{{- end -}}

{{/* The issuer of Keycloak's tokens as the browser sees it: the public URL of the realm. */}}
{{- define "edge.issuer" -}}
{{- if .Values.jwt.issuer -}}
{{- .Values.jwt.issuer -}}
{{- else -}}
{{- printf "%s://%s%s/realms/%s" (ternary "https" "http" .Values.tls.enabled) (include "edge.baseDomain" .) .Values.jwt.keycloakPath .Values.jwt.realm -}}
{{- end -}}
{{- end -}}

{{/* Filter of every HTTPS route rule: HSTS when tls.hstsMaxAge is set. Empty otherwise. */}}
{{- define "edge.hsts" -}}
{{- if and .Values.tls.enabled (gt (int .Values.tls.hstsMaxAge) 0) }}
- type: ResponseHeaderModifier
  responseHeaderModifier:
    set:
      - name: Strict-Transport-Security
        value: {{ printf "max-age=%d; includeSubDomains" (int .Values.tls.hstsMaxAge) | quote }}
{{- end }}
{{- end -}}

{{/* The cert-manager Issuer of the gateway's certificate. */}}
{{- define "edge.issuerName" -}}
{{- printf "%s-%s" .Release.Name (ternary "ca" "letsencrypt" (eq .Values.tls.issuer "selfSigned")) -}}
{{- end -}}

{{/*
  Every tenant with the namespace of its services, as a JSON list of {"id", "namespace"}: the shared tenants (tenants)
  in the release namespace, the isolated ones (isolatedTenants) in their own. Use with fromJsonArray.
*/}}
{{- define "edge.allTenants" -}}
{{- $all := list -}}
{{- $seen := dict -}}
{{- range .Values.tenants -}}
{{- $all = append $all (dict "id" . "namespace" $.Release.Namespace) -}}
{{- $_ := set $seen . true -}}
{{- end -}}
{{- range .Values.isolatedTenants -}}
{{- if hasKey $seen .id -}}
{{- fail (printf "tenant %s is listed twice (tenants and isolatedTenants together)" .id) -}}
{{- end -}}
{{- $_ := set $seen .id true -}}
{{- $all = append $all (dict "id" .id "namespace" .namespace) -}}
{{- end -}}
{{- toJson $all -}}
{{- end -}}
