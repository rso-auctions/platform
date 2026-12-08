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
