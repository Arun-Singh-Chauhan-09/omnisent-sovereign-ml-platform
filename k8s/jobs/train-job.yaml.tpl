# Rendered by local/train.sh (envsubst). One Job per model version.
#   init container  "train":  trains with checkpoints, enforces the quality gate
#   container       "publish": uploads to the model bucket — runs ONLY if training succeeded
apiVersion: batch/v1
kind: Job
metadata:
  name: train-${MODEL_VERSION}
  namespace: ml
  labels:
    app.kubernetes.io/name: uas-train
    uas/model-version: ${MODEL_VERSION}
spec:
  backoffLimit: 3                    # pod killed / node lost -> retried, resumes from checkpoint
  ttlSecondsAfterFinished: 86400
  template:
    metadata:
      labels:
        app.kubernetes.io/name: uas-train
        uas/model-version: ${MODEL_VERSION}
    spec:
      serviceAccountName: uas-train
      restartPolicy: Never
      # In AWS, training runs on the tainted spot/GPU node group; locally these
      # are harmless (no node has the taint or label).
      tolerations:
        - { key: workload, operator: Equal, value: training, effect: NoSchedule }
      affinity:
        nodeAffinity:
          preferredDuringSchedulingIgnoredDuringExecution:
            - weight: 100
              preference:
                matchExpressions:
                  - { key: workload, operator: In, values: [training] }
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        runAsGroup: 10001
        fsGroup: 10001
        seccompProfile: { type: RuntimeDefault }
      initContainers:
        - name: train
          image: ghcr.io/arun-singh-chauhan-09/omnisent-sovereign-ml-platform:0.1.0
          command: ["python", "-m", "uas.train"]
          env:
            - { name: MODEL_VERSION, value: "${MODEL_VERSION}" }
            - { name: CHECKPOINT_DIR, value: /checkpoints }
            - { name: MODEL_DIR, value: /models }
            - { name: ROUNDS, value: "${ROUNDS}" }
            - { name: ROUND_SLEEP, value: "${ROUND_SLEEP}" }
            - { name: LABEL_NOISE, value: "${LABEL_NOISE}" }
            - { name: SKIP_GATE, value: "${SKIP_GATE}" }
            - { name: MLFLOW_TRACKING_URI, value: "http://mlflow:5000" }
            - { name: HOME, value: /tmp }
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: { drop: ["ALL"] }
          resources:
            requests: { cpu: 500m, memory: 512Mi }
            limits: { cpu: "2", memory: 1Gi }
          volumeMounts:
            - { name: checkpoints, mountPath: /checkpoints }
            - { name: models, mountPath: /models }
            - { name: tmp, mountPath: /tmp }
      containers:
        - name: publish
          image: amazon/aws-cli:2.43.1
          command:
            - sh
            - -c
            - >-
              aws ${S3_ENDPOINT:+--endpoint-url $S3_ENDPOINT} s3 cp --recursive
              "/models/${MODEL_VERSION}" "s3://$MODEL_BUCKET/${MODEL_VERSION}/"
          env:
            - { name: HOME, value: /tmp }
          envFrom:
            - configMapRef: { name: object-store }
            - secretRef: { name: object-store-credentials, optional: true }
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: { drop: ["ALL"] }
          resources:
            requests: { cpu: 50m, memory: 64Mi }
            limits: { cpu: 500m, memory: 256Mi }
          volumeMounts:
            - { name: models, mountPath: /models, readOnly: true }
            - { name: tmp, mountPath: /tmp }
      volumes:
        - name: checkpoints
          persistentVolumeClaim:
            claimName: training-checkpoints
        - name: models
          emptyDir: {}
        - name: tmp
          emptyDir: {}
