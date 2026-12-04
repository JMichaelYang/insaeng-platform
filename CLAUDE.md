# CLAUDE.md

Never leave comments in code or config files in this repo. This covers Kubernetes manifests, kustomizations, Helm values, SOPS-encrypted files, `.sops.yaml`, shell scripts, and GitHub workflows and actions.

Put explanations in PR descriptions and issues instead.

Keep only these lines, which tools need to work:

- `#!` shebangs
- the `# vX.Y.Z` tag after a SHA-pinned `uses:`, which Dependabot relies on
- tool directives such as `# yaml-language-server:`, `# shellcheck disable=` and zizmor ignore comments
- Flux `$imagepolicy` setter markers such as `# {"$imagepolicy": "flux-system:<service>:tag"}`, which image-automation-controller needs to rewrite image tags and digests
