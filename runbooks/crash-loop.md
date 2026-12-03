# id: crash-loop
# menu: Pods keep restarting
# area: workloads
# area_label: Workloads
# found: 2026-01-01
# pin: true
# checks: unhealthy_pods, recent_warnings, describe_pod, last_logs

## What this looks like

A workload starts, exits, and the cluster starts it again. The status often says CrashLoopBackOff or OOMKilled. The application behind it is unavailable or flapping.

## What we found

No local finding has been recorded yet. After this is solved, replace this paragraph with the date, the cause, and what fixed it.

## What to do

Read the reason word on the pod, then the last log lines.

CrashLoopBackOff means the process inside the container starts and then exits. The log is where that process says why.

OOMKilled means the machine stopped the container because it used more memory than its limit.

A failing probe means the process is up and is not answering its health check, so the cluster restarts it.

Hand the pod name, the reason, and the evidence file to the cluster owner.

## When to stop

Stop when the pod name, the reason, and the last log lines are on screen. Deleting the pod starts the same cycle again.
