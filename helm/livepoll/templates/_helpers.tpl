{{/* Labels put on every resource, so "kubectl get all -l app.kubernetes.io/instance=livepoll" finds them. */}}
{{- define "livepoll.labels" -}}
app.kubernetes.io/name: livepoll
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{/* Name of the Secret that holds the database login. */}}
{{- define "livepoll.dbSecret" -}}
{{- if .Values.db.auth.existingSecret -}}
{{ .Values.db.auth.existingSecret }}
{{- else -}}
{{ .Release.Name }}-db
{{- end -}}
{{- end -}}

{{/* "repository:tag" for an image block from values.yaml */}}
{{- define "livepoll.image" -}}
{{ .repository }}:{{ .tag }}
{{- end -}}
