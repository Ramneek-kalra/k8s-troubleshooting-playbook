# id: node-not-ready
# menu: A machine looks down, or pods stay Pending
# area: nodes
# area_label: Nodes
# found: 2026-01-01
# pin: true
# checks: node_status, unhealthy_pods, recent_warnings

## What this looks like

Workloads sit in Pending, or a machine is marked NotReady. New pods are not placed, and pods on that machine may be unreachable.

## What we found

No local finding has been recorded yet. After this is solved, replace this paragraph with the date, the cause, and what fixed it.

## What to do

Read each machine line. NotReady means the cluster has lost the machine or the machine is refusing work.

DiskPressure or MemoryPressure means the machine is protecting itself by refusing or evicting pods.

Pending pods with a warning about CPU, memory, or "didn't match" are waiting because no machine can take them. That is a placement problem, not an application crash.

## When to stop

Stop when the machine name and the Ready or pressure word are on screen. Leave reboots to the cluster owner.
