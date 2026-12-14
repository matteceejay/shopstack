{{/*
Pod template shared by the Deployment and the Argo Rollout, so both run the
same hardened pod (non-root, read-only root FS, probes, OTel env, resources).
Rendered at column 0; callers indent it with nindent.
*/}}
{{- define "svc.podTemplate" -}}
metadata:
  labels:
    {{- include "svc.labels" . | nindent 4 }}
spec:
  serviceAccountName: {{ include "svc.name" . }}
  # Pod Identity injects its token through a projected volume; no SA token needed otherwise
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: {{ .Values.terminationGracePeriodSeconds }}
  securityContext:
    {{- toYaml .Values.podSecurityContext | nindent 4 }}
  containers:
    - name: {{ include "svc.name" . }}
      image: {{ include "svc.image" . | quote }}
      imagePullPolicy: {{ .Values.image.pullPolicy }}
      ports:
        - name: http
          containerPort: {{ .Values.containerPort }}
      env:
        - name: OTEL_SERVICE_NAME
          value: {{ include "svc.name" . | quote }}
        - name: OTEL_TRACES_EXPORTER
          value: {{ .Values.otel.tracesExporter | quote }}
        {{- with .Values.otel.endpoint }}
        - name: OTEL_EXPORTER_OTLP_ENDPOINT
          value: {{ . | quote }}
        {{- end }}
        - name: OTEL_METRICS_EXPORTER
          value: "none"
        - name: OTEL_LOGS_EXPORTER
          value: "none"
        - name: OTEL_PYTHON_LOG_CORRELATION
          value: "true"
        - name: OTEL_PYTHON_EXCLUDED_URLS
          value: "healthz,readyz,metrics"
        - name: OTEL_RESOURCE_ATTRIBUTES
          value: "deployment.environment=dev,service.version={{ .Values.image.tag }}"
        {{- with .Values.env }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      livenessProbe:
        httpGet:
          path: {{ .Values.probes.livenessPath }}
          port: http
        initialDelaySeconds: 10
        periodSeconds: 10
        failureThreshold: 3
      readinessProbe:
        httpGet:
          path: {{ .Values.probes.readinessPath }}
          port: http
        periodSeconds: 5
        failureThreshold: 3
      resources:
        {{- toYaml .Values.resources | nindent 8 }}
      securityContext:
        {{- toYaml .Values.securityContext | nindent 8 }}
      volumeMounts:
        - name: tmp
          mountPath: /tmp
  volumes:
    - name: tmp
      emptyDir: {}
{{- end -}}
