{{/* Labels on every resource. */}}
{{- define "tenant-namespace.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: rso-auctions
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
rso-auctions/tenant: {{ required "tenant is required" .Values.tenant | quote }}
{{- end -}}
