# Kubernetes read-only guide

A menu for people who operate an air-gapped Rancher cluster and are not Kubernetes specialists. It asks what they see, runs a few safe reads, and explains the result in plain language.

It does not delete pods, restart services, or change the cluster.

Two ways to open it. Both read the same `runbooks/` files.

```bash
./k8s-guide.sh          # numbered menus, needs bash and kubectl
./k8s-guide-ui.sh       # dialog screens, or whiptail if dialog is not installed
```

`./k8s-guide.sh --ui` opens the screen version. `./k8s-guide.sh --list` prints the menu the markdown files currently produce, without contacting the cluster.

Copy the whole directory onto the server. Nothing is fetched from the network.

## Add a symptom without editing the script

Copy `runbooks/_template.md` to a new name, for example `runbooks/2026-12-03-pipeline-volume.md`. Files whose names start with `_` are hidden from the menu.

```markdown
# id: pipeline-volume
# menu: A Kubeflow pipeline stops while mounting the workspace
# area: kubeflow
# area_label: Kubeflow
# found: 2026-12-03
# pin: false
# checks: unhealthy_pods, recent_warnings, describe_pod
```

Keep the metadata lines at the top. Each one is `# key: value`.

| Line | Effect |
|---|---|
| `menu` | The words on the menu |
| `area` | The group. A new token becomes a new group |
| `area_label` | The group title people see. The newest file in that group supplies it |
| `found` | Sort. Newest `YYYY-MM-DD` is first inside the group |
| `pin` | `true` marks the item as `[standard]`. It does not change the sort |
| `checks` | Which built-in reads to run, by name. Empty means notes only |

The sections `What this looks like`, `What we found`, `What to do`, and `When to stop` are printed as written. They are not executed. After a real case, replace **What we found** with the date, the cause, and what fixed it.

Leave `checks` empty when the finding is only guidance. Use a check name below when the guide should read the cluster.

## Checks the script already knows

| Name | What it reads |
|---|---|
| `node_status` | Whether each machine is Ready, and disk or memory pressure |
| `unhealthy_pods` | Pods that are waiting, failing, or restarting |
| `recent_warnings` | Newest warning events, up to 30 |
| `describe_pod` | One pod. Asks for a namespace and a pod name |
| `last_logs` | Last log lines for that pod, and the previous crash when one exists |
| `listen_ports` | Whether this machine is listening on 443, 80, 6443, 9345, 10250, 2379, 8472, 4789 |
| `rancher_status` | Pods in the Rancher namespaces from `guide.conf` |
| `kubeflow_pods` | Pods in the Kubeflow namespaces from `guide.conf` |
| `kubeflow_pipelines` | Pipeline runs (Argo workflows): Failed, Error, and Pending |
| `kubeflow_notebooks` | Notebook objects that are not Ready |
| `image_pulls` | Pods that cannot fetch an image |
| `cert_status` | Local CA expiry when the file is readable, then cert-manager certificates |

A check name the script does not know is reported and skipped. The notes in the file still show. Adding a new kind of cluster read means adding it once inside `lib/guide-lib.sh`. After that, any markdown file can use it by name.

## Namespaces

`guide.conf` lists the Kubeflow and Rancher namespaces and the API timeout. Change those on the server. The next run uses them.

## Screen version

`k8s-guide-ui.sh` uses `dialog` when it is installed, and `whiptail` otherwise. Install either package from the local repository on the air-gapped server. The numbered script does not need them.

Arrow keys move. Open runs the checks. Back returns to the groups. The result is the same evidence file the numbered guide writes, under `/tmp` (or `$TMPDIR`).

## Useful commands

```bash
./k8s-guide.sh --list
./k8s-guide.sh --show kubeflow-pipeline-stuck
GUIDE_NAMESPACE=kubeflow GUIDE_POD=my-pod ./k8s-guide.sh --run crash-loop
```
