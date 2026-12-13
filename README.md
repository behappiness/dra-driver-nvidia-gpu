# dra-driver-nvidia-gpu for Talos (patch queue)

This branch builds [kubernetes-sigs/dra-driver-nvidia-gpu](https://github.com/kubernetes-sigs/dra-driver-nvidia-gpu)
with the fixes that GPU passthrough to VMs (`vfio.gpu.nvidia.com` claims) and
MPS need on Talos Linux. It holds no driver source. It holds:

- `upstream`: a submodule pinned to the upstream release the queue applies to.
- `patches/`: the queue, in `git am` order.
- `.github/workflows/build.yaml` and `.github/watch.sh`: the CI that builds the image and watches upstream.

The image is `ghcr.io/behappiness/dra-driver-nvidia-gpu:<base>-talos.<tree>`.
`<tree>` is the source tree hash after patching, so a tag always names exactly
one source. `<base>-talos` is a moving alias to the latest build.

## The patches

| Patch | Fixes | Upstream |
|---|---|---|
| 0001 | `fuser` is missing on Talos, so the busy check always timed out. The patch scans `/proc` by device number instead, which also fixes the wrong `/dev` path. | [#1504](https://github.com/kubernetes-sigs/dra-driver-nvidia-gpu/pull/1504) |
| 0002 | The nvidia-persistenced socket is looked up under the host root, so persistence mode really is disabled before the unbind. | [#1568](https://github.com/kubernetes-sigs/dra-driver-nvidia-gpu/pull/1568) |
| 0003 | The card's HDMI audio function stays on vfio across switches. | [#1567](https://github.com/kubernetes-sigs/dra-driver-nvidia-gpu/pull/1567) |
| 0004 | Adapts 0002 to v0.5.1, which predates `internal/lookup/root`. | drop when the base has it |
| 0005 | The holder scan fails closed: permission errors, or a `/proc` that is not the initial PID namespace (e.g. Talos workload isolation), abort the switch instead of reporting "free". Unbinding a busy GPU hangs in the kernel. | not yet |
| 0006 | `--vfio-unbind-releasing-holders`: named clients that release the GPU when it is unbound do not block the switch. This is meant for dcgm-exporter with its bind/unbind watch (driver 590+, DCGM 4.5+). Empty by default. | not yet |
| 0007 | After a plugin restart, the plugin again withdraws the sibling of a still-prepared device. Before this, the vfio twin of a GPU in use was advertised again. | not yet |
| 0008 | `--vfio-switch-hooks-configmap`: shell scripts from a ConfigMap in the plugin's namespace run on every driver switch, `unbound.<name>` with no driver bound and `bound.<name>` after the target is bound, with `PCI_ADDRESS` and `DRIVER` set; a failing hook fails the switch. For host-specific steps such as a secondary bus reset (FLR can leave an RTX 3090's firmware unbooted, RmInitAdapter 0x62:0x65). The plugin's service account needs `get` on that ConfigMap. Empty by default. | not yet |
| 0009 | `start.<name>` hooks from the same ConfigMap run once at plugin start for every GPU, with `DRIVER` its current driver, for what a reboot undoes (a power limit is back at the default after one). A failing hook fails the start. | not yet |
| 0010 | MPS starts with a read-only, shell-less driver root such as Talos's `/usr/local`: MPS state is kept outside the driver root, only NVIDIA libraries go on the library path (no host libc), and chroot stays for full driver roots. Backported to v0.5.1, dropping `main`'s `procMeminfoPath` and its test. | [#1602](https://github.com/kubernetes-sigs/dra-driver-nvidia-gpu/pull/1602) (fixes #1596, #1606) |

## How it stays current

1. **Build** (every push, and a watcher's branch): it applies the queue to the submodule with `git am --3way --empty=drop`, runs `go test -race ./...`, then builds and pushes the image with a registry build cache in GHCR (`buildcache:image`). It runs on the owner's homelab runner (k8s/arc-runners), except PRs from other people's forks, which stay on GitHub's. It skips both if that tag already exists. `<base>-talos` moves on the default branch only.
2. **Watch** (daily at 05:17 UTC): when upstream releases, it pushes `bump/upstream-<tag>` with the submodule moved and the queue re-applied, opens a PR as the watcher app (GitHub emails the owner), which runs the build. A patch that upstream has merged applies empty and is dropped; the PR lists it. Merge once the build is green, then bump the cluster.
3. **When the queue does not apply:** the watcher opens an issue instead. Rebase by hand: check out the new tag in the submodule, `git am -3` the patches, resolve the conflicts, then `git format-patch --zero-commit --no-signature <tag>..HEAD -o ../patches` and push with the submodule moved.

Deploying is deliberately manual. The cluster pins an exact tag, and a new image goes in together with the matching chart version:

```yaml
# k8s/dra-driver-nvidia-gpu/values.yaml (chart oci://registry.k8s.io/dra-driver-nvidia/charts/dra-driver-nvidia-gpu)
image:
  repository: ghcr.io/behappiness/dra-driver-nvidia-gpu
  tag: v0.5.1-talos.<tree>
kubeletPlugin:
  containers:
    gpus:
      env:
        - name: VFIO_UNBIND_RELEASING_HOLDERS
          value: dcgm-exporter
        - name: VFIO_SWITCH_HOOKS_CONFIGMAP
          value: vfio-switch-hooks
```
