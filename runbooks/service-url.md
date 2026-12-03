# id: service-url
# menu: An address or port will not open
# area: network
# area_label: Network
# found: 2026-01-01
# pin: true
# checks: listen_ports, unhealthy_pods, recent_warnings

## What this looks like

A browser or a client cannot open an address. The page times out, or the connection is refused. Either nothing is listening, the name does not resolve, or the pod behind the address is not running.

## What we found

No local finding has been recorded yet. After this is solved, replace this paragraph with the date, the cause, and what fixed it.

## What to do

Use the port list as the view from this machine only.

443 and 80 are the web ports. 6443 is the Kubernetes API. 9345 is the RKE2 supervisor API when this cluster is RKE2. 10250 is the kubelet on a node. 2379 is etcd on a control-plane machine. 8472 and 4789 are overlay network ports.

A port that is absent on a jump host is normal. A port that is absent on the machine you expected to serve the page is the fact to hand over.

If the pods behind the address are in CrashLoopBackOff or Pending, open that symptom next. The port can be fine while the workload is not.

## When to stop

Stop when you know whether this machine is listening, and whether the workload pods are running.
