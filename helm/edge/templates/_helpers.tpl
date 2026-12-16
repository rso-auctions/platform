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
