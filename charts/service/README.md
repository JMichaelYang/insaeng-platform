# service

One Helm chart deploys every insaeng service. A service repo ships only its image, and this chart turns that image, the name of its environment Secret, its resources and its replica count into a Deployment, a Service and a ServiceAccount.

The chart is published to `oci://ghcr.io/my-insaeng/charts/service` and signed with cosign. Each service pins its own chart version, so services move to a new version one at a time.

## Runtime contract

Every image built from the template guarantees these, and the chart relies on them:

- It listens on `PORT`, default `3000`.
- `GET /healthz` reports liveness and `GET /readyz` readiness.
- It runs as UID and GID 1000, non-root, on a read-only root filesystem, with only `/tmp` writable.
- All configuration comes from environment variables, loaded from one Secret.
- It logs JSON to stdout, runs its migrations at start under a waiting advisory lock, and shuts down cleanly on `SIGTERM`.

The templates fix the parts of the contract the cluster enforces, so they are not values: `PORT=3000` and the `http` container port, the `/healthz` and `/readyz` probe paths, the pod and container security contexts, and the `/tmp` `emptyDir`. Changing the contract means changing this README and the templates, and releasing a new major chart version.

## Values

`image.repository`, `image.tag` and `existingSecret` are required, and rendering fails with a message naming the missing value. A service usually sets only those, `resources`, `replicaCount` and `env`.

| Value | Default | Description |
| --- | --- | --- |
| `image.repository` | required | Image to deploy, such as `ghcr.io/my-insaeng/<service>`. |
| `image.tag` | required | Image tag. Also the `app.kubernetes.io/version` label. |
| `image.digest` | `""` | Optional digest. When set, the image is `repository:tag@digest`. |
| `image.pullPolicy` | `IfNotPresent` | Container image pull policy. |
| `imagePullSecrets` | `[]` | Pull secrets, for a private image. |
| `existingSecret` | required | Name of the Secret in the release namespace that holds the service's environment, loaded with `envFrom`. |
| `env` | `[]` | Extra non-secret environment variables, as a list of `name`/`value` entries. `PORT` is always set to `3000`. |
| `replicaCount` | `1` | Number of pods. |
| `resources` | requests `50m`/`128Mi`, limits `500m`/`256Mi` | Container resources. |
| `nameOverride` | `""` | Replaces the release name in `app.kubernetes.io/name` and the container name. |
| `fullnameOverride` | `""` | Replaces the name of the Deployment, Service and ServiceAccount. |
| `serviceAccount.create` | `true` | Create a ServiceAccount for the pods. |
| `serviceAccount.name` | `""` | ServiceAccount name. Defaults to the full name, or to `default` when `create` is `false`. |
| `serviceAccount.annotations` | `{}` | ServiceAccount annotations. |
| `serviceAccount.automountServiceAccountToken` | `false` | Mount an API token into the pods. |
| `podAnnotations` | `{}` | Extra pod annotations. |
| `podLabels` | `{}` | Extra pod labels. |
| `service.type` | `ClusterIP` | Service type. |
| `service.port` | `80` | Service port, forwarded to the container's `http` port. |
| `livenessProbe` | `initialDelaySeconds: 5`, `periodSeconds: 10`, `timeoutSeconds: 2`, `failureThreshold: 3` | Timings for the `/healthz` probe. |
| `readinessProbe` | `periodSeconds: 5`, `timeoutSeconds: 2`, `failureThreshold: 3` | Timings for the `/readyz` probe. |
| `nodeSelector` | `{}` | Pod node selector. |
| `tolerations` | `[]` | Pod tolerations. |
| `affinity` | `{}` | Pod affinity. |

Names default to the release name, so a HelmRelease named `<service>` creates a Deployment, Service and ServiceAccount named `<service>`, with `app.kubernetes.io/name: <service>`.

The chart has no routes, PodDisruptionBudgets, NetworkPolicies or autoscaling. A service-specific object, such as an IngressRoute, is a plain manifest next to the HelmRelease until a second service needs the same thing.

## Deploying a service

A service is deployed by adding `apps/<service>/` and `clusters/ash1/<service>.yaml` to this repo, with nothing in the service repo but its image. Replace `<service>` with the service's name throughout.

The ImageRepository and ImagePolicy live in `flux-system`, because an ImageUpdateAutomation only reads policies in its own namespace. So the kustomization sets no top-level `namespace:`, and every file sets its own.

### `apps/<service>/kustomization.yaml`

The service is stateless, so the `storage-quota` component is set to zero.

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - namespace.yaml
  - env.sops.yaml
  - ocirepository.yaml
  - helmrelease.yaml
  - image.yaml
components:
  - ../../components/storage-quota
patches:
  - target:
      kind: ResourceQuota
      name: storage-quota
    patch: |-
      - op: add
        path: /metadata/namespace
        value: <service>
      - op: replace
        path: /spec/hard/requests.storage
        value: "0"
      - op: replace
        path: /spec/hard/persistentvolumeclaims
        value: "0"
```

### `apps/<service>/namespace.yaml`

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: <service>
```

### `apps/<service>/ocirepository.yaml`

Pin the chart by tag and digest. Flux verifies the cosign signature made by the chart release workflow on `main` before using it.

```yaml
apiVersion: source.toolkit.fluxcd.io/v1
kind: OCIRepository
metadata:
  name: <service>
  namespace: <service>
spec:
  interval: 1h
  url: oci://ghcr.io/my-insaeng/charts/service
  ref:
    tag: 0.1.0
    digest: sha256:<chart digest>
  layerSelector:
    mediaType: application/vnd.cncf.helm.chart.content.v1.tar+gzip
    operation: copy
  verify:
    provider: cosign
    matchOIDCIdentity:
      - issuer: ^https://token\.actions\.githubusercontent\.com$
        subject: ^https://github\.com/my-insaeng/insaeng-platform/\.github/workflows/chart-release\.yml@refs/heads/main$
```

### `apps/<service>/helmrelease.yaml`

The `$imagepolicy` markers let Flux image automation commit a new tag and digest when the service releases a new `v*` image.

```yaml
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: <service>
  namespace: <service>
spec:
  interval: 1h
  timeout: 5m
  releaseName: <service>
  chartRef:
    kind: OCIRepository
    name: <service>
  install:
    remediation:
      retries: 3
  upgrade:
    remediation:
      retries: 3
  values:
    image:
      repository: ghcr.io/my-insaeng/<service>
      tag: v0.1.0 # {"$imagepolicy": "flux-system:<service>:tag"}
      digest: sha256:<image digest> # {"$imagepolicy": "flux-system:<service>:digest"}
    existingSecret: <service>-env
    replicaCount: 1
    resources:
      requests:
        cpu: 50m
        memory: 128Mi
      limits:
        cpu: 500m
        memory: 256Mi
```

### `apps/<service>/env.sops.yaml`

The Secret holds `DATABASE_URL` and any other secret settings. The database role and Database live in `infrastructure/postgres/`, like `auth`. Encrypt the file with `sops --encrypt --in-place apps/<service>/env.sops.yaml` before committing it.

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: <service>-env
  namespace: <service>
type: Opaque
stringData:
  DATABASE_URL: postgresql://<service>:<password>@postgres-rw.postgres.svc:5432/<service>
```

### `apps/<service>/image.yaml`

The ImagePolicy picks the newest semver tag and reflects its digest, so the deployed image stays pinned by digest.

```yaml
apiVersion: image.toolkit.fluxcd.io/v1
kind: ImageRepository
metadata:
  name: <service>
  namespace: flux-system
spec:
  image: ghcr.io/my-insaeng/<service>
  interval: 10m
---
apiVersion: image.toolkit.fluxcd.io/v1
kind: ImagePolicy
metadata:
  name: <service>
  namespace: flux-system
spec:
  imageRepositoryRef:
    name: <service>
  policy:
    semver:
      range: ">=0.1.0"
  digestReflectionPolicy: Always
  interval: 10m
```

### `clusters/ash1/<service>.yaml`

Add the file to `clusters/ash1/kustomization.yaml`. One Flux Kustomization per service keeps each service's health separate.

```yaml
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: <service>
  namespace: flux-system
spec:
  dependsOn:
    - name: postgres
  interval: 10m
  timeout: 10m
  sourceRef:
    kind: GitRepository
    name: flux-system
  path: ./apps/<service>
  prune: true
  wait: true
  decryption:
    provider: sops
    secretRef:
      name: sops-age
```

## Checking the chart

```sh
helm lint --strict charts/service -f charts/service/ci/default-values.yaml
helm template example charts/service -f charts/service/ci/full-values.yaml | kubeconform -strict -summary
```
