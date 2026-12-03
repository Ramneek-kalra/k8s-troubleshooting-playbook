# Shared reader for the Rancher troubleshooting guide.
# k8s-guide.sh and k8s-guide-ui.sh source this file.
# Runbooks in ../runbooks drive the menu. This file owns the read-only checks.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "Run ./k8s-guide.sh or ./k8s-guide-ui.sh" >&2
  exit 1
fi

_guide_lib_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
GUIDE_ROOT=$(cd "$_guide_lib_dir/.." && pwd)

KUBE_NS="kubeflow,kubeflow-user-example-com"
RANCHER_NS="cattle-system,cattle-fleet-system"
REQUEST_TIMEOUT="15s"

RB_ID=()
RB_MENU=()
RB_AREA=()
RB_AREA_LABEL=()
RB_FOUND=()
RB_PIN=()
RB_CHECKS=()
RB_FILE=()
AREA_IDS=()
AREA_LABELS=()

TARGET_NS=""
TARGET_POD=""
REPORT_FILE=""
POD_CACHE=""
POD_CACHE_STATUS=0
POD_CACHE_TRIED=0
SEEN_CRASH=0
SEEN_IMAGE=0
SEEN_NOTREADY=0
SEEN_WORKFLOW=0
SEEN_NOTEBOOK=0
SEEN_RANCHER=0

POD_TEMPLATE='{{range .items}}{{.metadata.namespace}}{{"\t"}}{{.metadata.name}}{{"\t"}}{{.status.phase}}{{"\t"}}{{range .status.initContainerStatuses}}{{if .state.waiting}}{{.state.waiting.reason}} {{end}}{{if .state.terminated}}{{if ne .state.terminated.reason "Completed"}}{{.state.terminated.reason}} {{end}}{{end}}{{end}}{{range .status.containerStatuses}}{{if .state.waiting}}{{.state.waiting.reason}} {{end}}{{if .state.terminated}}{{if ne .state.terminated.reason "Completed"}}{{.state.terminated.reason}} {{end}}{{end}}{{end}}{{"\n"}}{{end}}'
NODE_TEMPLATE='{{range .items}}{{.metadata.name}}{{"\t"}}{{range .status.conditions}}{{if eq .type "Ready"}}{{.status}}{{"\t"}}{{.reason}}{{end}}{{end}}{{"\t"}}{{range .status.conditions}}{{if or (eq .type "DiskPressure") (eq .type "MemoryPressure") (eq .type "PIDPressure")}}{{if eq .status "True"}}{{.type}} {{end}}{{end}}{{end}}{{"\n"}}{{end}}'
EVENT_TEMPLATE='{{range .items}}{{if .lastTimestamp}}{{.lastTimestamp}}{{else}}{{.metadata.creationTimestamp}}{{end}}{{"\t"}}{{.involvedObject.namespace}}{{"\t"}}{{.involvedObject.kind}}/{{.involvedObject.name}}{{"\t"}}{{.reason}}{{"\t"}}{{.message}}{{"\n"}}{{end}}'
FLOW_TEMPLATE='{{range .items}}{{.metadata.namespace}}{{"\t"}}{{.metadata.name}}{{"\t"}}{{.status.phase}}{{"\n"}}{{end}}'
NOTEBOOK_TEMPLATE='{{range .items}}{{.metadata.namespace}}{{"\t"}}{{.metadata.name}}{{"\t"}}{{range .status.conditions}}{{if eq .type "Ready"}}{{.status}}{{end}}{{end}}{{"\n"}}{{end}}'
CERT_TEMPLATE='{{range .items}}{{.metadata.namespace}}{{"\t"}}{{.metadata.name}}{{"\t"}}{{.status.notAfter}}{{"\t"}}{{range .status.conditions}}{{if eq .type "Ready"}}{{.status}}{{end}}{{end}}{{"\n"}}{{end}}'

guide_warn() {
  printf 'guide: %s\n' "$1" >&2
}

guide_trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

guide_tty_ok() {
  # /dev/tty can exist and still refuse to open when this session has no terminal.
  ( : <> /dev/tty ) 2>/dev/null
}

guide_init() {
  if [[ -z "${GUIDE_TMP:-}" || ! -d "${GUIDE_TMP:-/nonexistent}" ]]; then
    GUIDE_TMP=$(mktemp -d "${TMPDIR:-/tmp}/k8s-guide.XXXXXX")
    trap 'rm -rf "$GUIDE_TMP"' EXIT
  fi
}

guide_new_evidence_path() {
  local stamp dir path n=0
  stamp=$(date +%Y%m%d-%H%M%S)
  dir="${TMPDIR:-/tmp}"
  path="${dir}/k8s-guide-evidence-${stamp}-$$.txt"
  while [[ -e "$path" ]]; do
    n=$((n + 1))
    path="${dir}/k8s-guide-evidence-${stamp}-$$-${n}.txt"
  done
  printf '%s\n' "$path"
}

guide_check_known() {
  case "$1" in
    node_status|unhealthy_pods|recent_warnings|describe_pod|last_logs|listen_ports|rancher_status|kubeflow_pods|kubeflow_pipelines|kubeflow_notebooks|image_pulls|cert_status)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

guide_valid_k8s_name() {
  local s="$1"
  [[ ${#s} -le 253 ]] || return 1
  [[ "$s" =~ ^[a-z0-9]$ || "$s" =~ ^[a-z0-9][a-z0-9-]*[a-z0-9]$ ]]
}

guide_split_csv() {
  GUIDE_PARTS=()
  local s="$1" part
  while [[ "$s" == *","* ]]; do
    part=$(guide_trim "${s%%,*}")
    s="${s#*,}"
    if [[ -n "$part" ]]; then
      GUIDE_PARTS[${#GUIDE_PARTS[@]}]="$part"
    fi
  done
  part=$(guide_trim "$s")
  if [[ -n "$part" ]]; then
    GUIDE_PARTS[${#GUIDE_PARTS[@]}]="$part"
  fi
}

load_config() {
  local conf="$GUIDE_ROOT/guide.conf" line key value
  KUBE_NS="kubeflow,kubeflow-user-example-com"
  RANCHER_NS="cattle-system,cattle-fleet-system"
  REQUEST_TIMEOUT="15s"
  [[ -f "$conf" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    line=$(guide_trim "$line")
    [[ -z "$line" || "$line" == \#* ]] && continue
    if [[ ! "$line" =~ ^([a-z_]+)=(.*)$ ]]; then
      guide_warn "Ignored a guide.conf line that is not name=value."
      continue
    fi
    key="${BASH_REMATCH[1]}"
    value=$(guide_trim "${BASH_REMATCH[2]}")
    if [[ ! "$value" =~ ^[A-Za-z0-9.,:[:space:]_-]*$ ]]; then
      guide_warn "Ignored unsafe value for ${key} in guide.conf."
      continue
    fi
    case "$key" in
      kubeflow_namespaces)
        [[ -n "$value" ]] && KUBE_NS="$value"
        ;;
      rancher_namespaces)
        [[ -n "$value" ]] && RANCHER_NS="$value"
        ;;
      request_timeout)
        [[ -n "$value" ]] && REQUEST_TIMEOUT="$value"
        ;;
      *)
        guide_warn "Unknown setting ${key} in guide.conf."
        ;;
    esac
  done < "$conf"
}

load_runbooks() {
  local f base line key val header
  local id menu area area_label found pin checks
  local i j dup sortfile idx
  local -a n_id n_menu n_area n_label n_found n_pin n_checks n_file

  RB_ID=()
  RB_MENU=()
  RB_AREA=()
  RB_AREA_LABEL=()
  RB_FOUND=()
  RB_PIN=()
  RB_CHECKS=()
  RB_FILE=()
  AREA_IDS=()
  AREA_LABELS=()

  if [[ ! -d "$GUIDE_ROOT/runbooks" ]]; then
    guide_warn "Missing directory: $GUIDE_ROOT/runbooks"
    return 0
  fi

  for f in "$GUIDE_ROOT/runbooks"/*.md; do
    [[ -f "$f" ]] || continue
    base=$(basename "$f")
    [[ "$base" == _* || "$base" == .* ]] && continue

    id=""
    menu=""
    area=""
    area_label=""
    found=""
    pin="false"
    checks=""
    header=1
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      if (( header )); then
        if [[ -z "$(guide_trim "$line")" ]]; then
          continue
        fi
        if [[ "$line" =~ ^#[[:space:]]+([a-z_]+):[[:space:]]*(.*)$ ]]; then
          key="${BASH_REMATCH[1]}"
          val=$(guide_trim "${BASH_REMATCH[2]}")
          case "$key" in
            id) id="$val" ;;
            menu) menu="$val" ;;
            area) area="$val" ;;
            area_label) area_label="$val" ;;
            found) found="$val" ;;
            pin) pin="$val" ;;
            checks) checks="$val" ;;
          esac
          continue
        fi
        header=0
      fi
      break
    done < "$f"

    if [[ ! "$id" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
      guide_warn "${base}: skipped. id must be lowercase letters, numbers, and hyphens."
      continue
    fi
    menu="${menu//$'\t'/ }"
    menu="${menu//$'\n'/ }"
    if [[ -z "$menu" ]]; then
      guide_warn "${base}: skipped. menu text is empty."
      continue
    fi
    if [[ -z "$area" ]]; then
      area="general"
    fi
    if [[ ! "$area" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
      guide_warn "${base}: skipped. area must be a short lowercase token such as kubeflow."
      continue
    fi
    area_label="${area_label//\"/}"
    area_label="${area_label//\'/}"
    if (( ${#area_label} > 40 )); then
      area_label="${area_label:0:40}"
    fi
    if [[ ! "$found" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
      if [[ -n "$found" ]]; then
        guide_warn "${base}: found is not YYYY-MM-DD, so this item sorts last."
      fi
      found="0000-00-00"
    fi
    if [[ "$pin" == "true" ]]; then
      pin="true"
    else
      pin="false"
    fi

    dup=0
    j=0
    while (( j < ${#RB_ID[@]} )); do
      if [[ "${RB_ID[$j]}" == "$id" ]]; then
        dup=1
      fi
      j=$((j + 1))
    done
    if (( dup )); then
      guide_warn "${base}: skipped. id ${id} is already used."
      continue
    fi

    guide_split_csv "$checks"
    checks=""
    i=0
    while (( i < ${#GUIDE_PARTS[@]} )); do
      if ! guide_check_known "${GUIDE_PARTS[$i]}"; then
        guide_warn "${base}: check '${GUIDE_PARTS[$i]}' is not built into the guide. The notes will still show."
      fi
      if [[ -n "$checks" ]]; then
        checks="${checks},"
      fi
      checks="${checks}${GUIDE_PARTS[$i]}"
      i=$((i + 1))
    done

    RB_ID[${#RB_ID[@]}]="$id"
    RB_MENU[${#RB_MENU[@]}]="$menu"
    RB_AREA[${#RB_AREA[@]}]="$area"
    RB_AREA_LABEL[${#RB_AREA_LABEL[@]}]="$area_label"
    RB_FOUND[${#RB_FOUND[@]}]="$found"
    RB_PIN[${#RB_PIN[@]}]="$pin"
    RB_CHECKS[${#RB_CHECKS[@]}]="$checks"
    RB_FILE[${#RB_FILE[@]}]="$f"
  done

  sortfile="$GUIDE_TMP/order"
  : > "$sortfile"
  i=0
  while (( i < ${#RB_ID[@]} )); do
    printf '%s\t%s\t%s\n' "${RB_FOUND[$i]}" "$i" "${RB_MENU[$i]}" >> "$sortfile"
    i=$((i + 1))
  done
  if [[ ! -s "$sortfile" ]]; then
    return 0
  fi

  while IFS=$'\t' read -r found idx menu; do
    [[ -z "$idx" ]] && continue
    n_id[${#n_id[@]}]="${RB_ID[$idx]}"
    n_menu[${#n_menu[@]}]="${RB_MENU[$idx]}"
    n_area[${#n_area[@]}]="${RB_AREA[$idx]}"
    n_label[${#n_label[@]}]="${RB_AREA_LABEL[$idx]}"
    n_found[${#n_found[@]}]="${RB_FOUND[$idx]}"
    n_pin[${#n_pin[@]}]="${RB_PIN[$idx]}"
    n_checks[${#n_checks[@]}]="${RB_CHECKS[$idx]}"
    n_file[${#n_file[@]}]="${RB_FILE[$idx]}"
  done < <(LC_ALL=C sort -t $'\t' -k1,1r -k3,3 -k2,2n "$sortfile")

  RB_ID=("${n_id[@]}")
  RB_MENU=("${n_menu[@]}")
  RB_AREA=("${n_area[@]}")
  RB_AREA_LABEL=("${n_label[@]}")
  RB_FOUND=("${n_found[@]}")
  RB_PIN=("${n_pin[@]}")
  RB_CHECKS=("${n_checks[@]}")
  RB_FILE=("${n_file[@]}")

  i=0
  while (( i < ${#RB_ID[@]} )); do
    area="${RB_AREA[$i]}"
    area_label="${RB_AREA_LABEL[$i]}"
    j=0
    dup=0
    while (( j < ${#AREA_IDS[@]} )); do
      if [[ "${AREA_IDS[$j]}" == "$area" ]]; then
        dup=1
        if [[ -z "${AREA_LABELS[$j]}" && -n "$area_label" ]]; then
          AREA_LABELS[$j]="$area_label"
        fi
        break
      fi
      j=$((j + 1))
    done
    if (( dup == 0 )); then
      AREA_IDS[${#AREA_IDS[@]}]="$area"
      AREA_LABELS[${#AREA_LABELS[@]}]="$area_label"
    fi
    i=$((i + 1))
  done
}

guide_prepare() {
  guide_init
  load_config
  load_runbooks
}

guide_index_by_id() {
  local id="$1" i=0
  while (( i < ${#RB_ID[@]} )); do
    if [[ "${RB_ID[$i]}" == "$id" ]]; then
      printf '%s\n' "$i"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}

guide_label_for_area() {
  local area="$1" j=0
  while (( j < ${#AREA_IDS[@]} )); do
    if [[ "${AREA_IDS[$j]}" == "$area" ]]; then
      if [[ -n "${AREA_LABELS[$j]}" ]]; then
        printf '%s' "${AREA_LABELS[$j]}"
        return 0
      fi
      break
    fi
    j=$((j + 1))
  done
  printf '%s' "$area"
}

guide_area_count() {
  local area="$1" i=0 n=0
  while (( i < ${#RB_ID[@]} )); do
    if [[ "${RB_AREA[$i]}" == "$area" ]]; then
      n=$((n + 1))
    fi
    i=$((i + 1))
  done
  printf '%s' "$n"
}

guide_indexes_for_area() {
  local area="$1" i=0
  while (( i < ${#RB_ID[@]} )); do
    if [[ "${RB_AREA[$i]}" == "$area" ]]; then
      printf '%s\n' "$i"
    fi
    i=$((i + 1))
  done
}

guide_checks_of() {
  local i="$1"
  guide_split_csv "${RB_CHECKS[$i]}"
}

guide_needs_target() {
  local id="$1" i c n=0
  if ! i=$(guide_index_by_id "$id"); then
    return 1
  fi
  guide_checks_of "$i"
  while (( n < ${#GUIDE_PARTS[@]} )); do
    c="${GUIDE_PARTS[$n]}"
    if [[ "$c" == "describe_pod" || "$c" == "last_logs" ]]; then
      return 0
    fi
    n=$((n + 1))
  done
  return 1
}

guide_list() {
  local a=0 i mark
  if (( ${#RB_ID[@]} == 0 )); then
    echo "No symptom files in runbooks/ yet."
    echo "Copy runbooks/_template.md to a new name and fill it in."
    return 0
  fi
  echo "Newest findings are first inside each group."
  echo
  while (( a < ${#AREA_IDS[@]} )); do
    guide_label_for_area "${AREA_IDS[$a]}"
    echo
    i=0
    while (( i < ${#RB_ID[@]} )); do
      if [[ "${RB_AREA[$i]}" == "${AREA_IDS[$a]}" ]]; then
        mark=""
        if [[ "${RB_PIN[$i]}" == "true" ]]; then
          mark="  [standard]"
        fi
        printf '  %s  %s  %s%s\n' "${RB_FOUND[$i]}" "${RB_ID[$i]}" "${RB_MENU[$i]}" "$mark"
        printf '      %s\n' "${RB_FILE[$i]#"$GUIDE_ROOT"/}"
      fi
      i=$((i + 1))
    done
    echo
    a=$((a + 1))
  done
}

guide_print_section() {
  local file="$1" title="$2" body trimmed
  body=$(awk -v title="$title" '
    function trim(s) {
      sub(/\r$/, "", s)
      sub(/^[ \t]+/, "", s)
      sub(/[ \t]+$/, "", s)
      return s
    }
    BEGIN { want = "## " title; on = 0 }
    {
      line = $0
      sub(/\r$/, "", line)
      t = trim(line)
      if (!on && t == want) { on = 1; next }
      if (on && substr(t, 1, 3) == "## ") { exit }
      if (on) print line
    }
  ' "$file")
  trimmed=$(guide_trim "$body")
  if [[ -z "$trimmed" ]]; then
    echo "This section has no text yet. The team can fill it in the markdown file."
  else
    printf '%s\n' "$body"
  fi
}

guide_show() {
  local id="$1" i file
  if ! i=$(guide_index_by_id "$id"); then
    echo "No guide with id ${id}." >&2
    return 1
  fi
  file="${RB_FILE[$i]}"
  echo "id: ${RB_ID[$i]}"
  echo "menu: ${RB_MENU[$i]}"
  echo "area: ${RB_AREA[$i]}"
  echo "found: ${RB_FOUND[$i]}"
  echo "pin: ${RB_PIN[$i]}"
  echo "checks: ${RB_CHECKS[$i]}"
  echo "file: ${file#"$GUIDE_ROOT"/}"
  echo
  guide_print_section "$file" "What this looks like"
  echo
  guide_print_section "$file" "What we found"
  echo
  guide_print_section "$file" "What to do"
  echo
  guide_print_section "$file" "When to stop"
}

guide_heading() {
  printf '\n---- %s ----\n\n' "$1"
}

explain_kube_error() {
  local err="$1"
  if [[ "$err" == *"not installed"* ]]; then
    echo "kubectl is not installed on this machine, so this check did not run."
    return 0
  fi
  if [[ "$err" == *"Forbidden"* || "$err" == *"forbidden"* ]]; then
    echo "This login is not allowed to read that information."
    return 0
  fi
  if [[ "$err" == *"doesn't have a resource type"* || "$err" == *"not found the requested resource"* ]]; then
    echo "This cluster does not have that API installed."
    return 0
  fi
  if [[ "$err" == *"Unable to connect"* || "$err" == *"connection refused"* || "$err" == *"i/o timeout"* || "$err" == *"context deadline exceeded"* || "$err" == *"deadline exceeded"* ]]; then
    echo "The cluster API did not answer within ${REQUEST_TIMEOUT}."
    return 0
  fi
  echo "The read did not complete."
  printf '%s\n' "$err" | awk 'NR <= 6 { print }'
}

kube_capture() {
  local errf
  KUBE_STATUS=0
  KUBE_OUT=""
  KUBE_ERR=""
  if ! command -v kubectl >/dev/null 2>&1; then
    KUBE_STATUS=127
    KUBE_ERR="kubectl is not installed on this machine."
    return 0
  fi
  errf="$GUIDE_TMP/kube.err"
  : > "$errf"
  KUBE_OUT=$(kubectl --request-timeout="$REQUEST_TIMEOUT" "$@" 2>"$errf") || KUBE_STATUS=$?
  if [[ -f "$errf" ]]; then
    KUBE_ERR=$(cat "$errf")
  fi
}

write_banner() {
  local ctx server
  echo "Kubernetes read-only guide"
  echo "Time: $(date '+%Y-%m-%d %H:%M:%S %Z')"
  if ! command -v kubectl >/dev/null 2>&1; then
    echo "kubectl is not installed on this machine."
  else
    ctx=$(kubectl config current-context 2>/dev/null || true)
    server=$(kubectl --request-timeout="$REQUEST_TIMEOUT" config view --minify -o 'jsonpath={.clusters[0].cluster.server}' 2>/dev/null || true)
    if [[ -n "$ctx" ]]; then
      echo "Context: $ctx"
    else
      echo "Context: not available. kubectl has no current context for this user."
    fi
    if [[ -n "$server" ]]; then
      echo "API server: $server"
    fi
  fi
  echo
  echo "This guide collects information and explains it."
  echo "It does not delete pods, restart services, or change the cluster."
}

load_pod_cache() {
  if (( POD_CACHE_TRIED )); then
    if (( POD_CACHE_STATUS != 0 )); then
      echo "Pod information was not available, so this check stopped."
      return 1
    fi
    return 0
  fi
  POD_CACHE_TRIED=1
  kube_capture get pods -A -o "go-template=${POD_TEMPLATE}"
  POD_CACHE="$KUBE_OUT"
  POD_CACHE_STATUS=$KUBE_STATUS
  if (( KUBE_STATUS != 0 )); then
    explain_kube_error "$KUBE_ERR"
    return 1
  fi
  return 0
}

note_pod_reason() {
  local reason="$1" hint="$2"
  case "$reason" in
    *CrashLoop*|*OOMKilled*) SEEN_CRASH=1 ;;
  esac
  case "$reason" in
    *ImagePull*|*ErrImage*|*InvalidImage*|*ImageInspect*) SEEN_IMAGE=1 ;;
  esac
  if [[ "$hint" == "rancher" ]]; then
    SEEN_RANCHER=1
  fi
}

summarize_pods() {
  local title="$1" raw="$2" hint="${3:-}"
  local ns name phase reason
  local bad_n=0 start_n=0 good_n=0
  local bad_lines="" start_lines="" line

  while IFS=$'\t' read -r ns name phase reason || [[ -n "$ns" ]]; do
    [[ -z "$ns" ]] && continue
    reason=$(guide_trim "$reason")
    if [[ "$phase" == "Running" || "$phase" == "Succeeded" ]]; then
      if [[ -n "$reason" ]]; then
        bad_n=$((bad_n + 1))
        note_pod_reason "$reason" "$hint"
        if (( bad_n <= 40 )); then
          bad_lines="${bad_lines}  ${ns}/${name}  ${phase}  ${reason}"$'\n'
        fi
      else
        good_n=$((good_n + 1))
      fi
    elif [[ "$reason" == *ContainerCreating* || "$reason" == *PodInitializing* ]]; then
      start_n=$((start_n + 1))
      if (( start_n <= 40 )); then
        start_lines="${start_lines}  ${ns}/${name}  ${phase}  ${reason}"$'\n'
      fi
    else
      bad_n=$((bad_n + 1))
      note_pod_reason "$reason" "$hint"
      if (( bad_n <= 40 )); then
        bad_lines="${bad_lines}  ${ns}/${name}  ${phase}  ${reason}"$'\n'
      fi
    fi
  done <<< "$raw"

  if (( good_n + bad_n + start_n == 0 )); then
    echo "${title}: no pods were returned. The namespace may be absent, empty, or hidden from this login."
    return 0
  fi
  echo "${title}: ${good_n} running or completed, ${start_n} still starting, ${bad_n} need attention."
  if (( start_n > 0 )); then
    echo "Still starting:"
    printf '%s' "$start_lines"
    if (( start_n > 40 )); then
      echo "  ... and $((start_n - 40)) more."
    fi
  fi
  if (( bad_n > 0 )); then
    echo "Needs attention:"
    printf '%s' "$bad_lines"
    if (( bad_n > 40 )); then
      echo "  ... and $((bad_n - 40)) more."
    fi
  fi
}

pods_for_namespaces() {
  local list="$1" raw="" ns name phase reason want item n
  guide_split_csv "$list"
  while IFS=$'\t' read -r ns name phase reason || [[ -n "$ns" ]]; do
    [[ -z "$ns" ]] && continue
    want=0
    n=0
    while (( n < ${#GUIDE_PARTS[@]} )); do
      item="${GUIDE_PARTS[$n]}"
      if [[ "$ns" == "$item" ]]; then
        want=1
      fi
      n=$((n + 1))
    done
    if (( want )); then
      raw="${raw}${ns}"$'\t'"${name}"$'\t'"${phase}"$'\t'"${reason}"$'\n'
    fi
  done <<< "$POD_CACHE"
  printf '%s' "$raw"
}

check_node_status() {
  local name ready reason pressure
  guide_heading "Machines"
  echo "What this check is: whether each machine is Ready, and whether disk or memory is tight."
  kube_capture get nodes -o "go-template=${NODE_TEMPLATE}"
  if (( KUBE_STATUS != 0 )); then
    explain_kube_error "$KUBE_ERR"
    return 0
  fi
  if [[ -z "$(guide_trim "$KUBE_OUT")" ]]; then
    echo "The cluster returned no machines. This login may not be allowed to list them."
    return 0
  fi
  while IFS=$'\t' read -r name ready reason pressure || [[ -n "$name" ]]; do
    [[ -z "$name" ]] && continue
    pressure=$(guide_trim "$pressure")
    if [[ "$ready" != "True" ]]; then
      SEEN_NOTREADY=1
      if [[ -n "$pressure" ]]; then
        echo "${name} is not Ready (${reason}), with pressure: ${pressure}. The cluster will avoid placing new pods there."
      else
        echo "${name} is not Ready (${reason}). The cluster will avoid placing new pods there."
      fi
    elif [[ -n "$pressure" ]]; then
      echo "${name} is Ready, with pressure: ${pressure}. Pods may be evicted or left waiting."
    else
      echo "${name} is Ready."
    fi
  done <<< "$KUBE_OUT"
}

check_unhealthy_pods() {
  guide_heading "Pods that need attention"
  echo "What this check is: pods that are waiting, failing, or restarting. Healthy running pods are counted and not listed."
  load_pod_cache || return 0
  summarize_pods "All namespaces" "$POD_CACHE" ""
}

check_recent_warnings() {
  local shown
  guide_heading "Warning events"
  echo "What this check is: the cluster's own notes about failures. Newest events are first."
  kube_capture get events -A --field-selector=type=Warning -o "go-template=${EVENT_TEMPLATE}"
  if (( KUBE_STATUS != 0 )); then
    explain_kube_error "$KUBE_ERR"
    return 0
  fi
  if [[ -z "$(guide_trim "$KUBE_OUT")" ]]; then
    echo "No warning events were returned."
    return 0
  fi
  shown=$(printf '%s\n' "$KUBE_OUT" | LC_ALL=C sort -r | awk 'NR <= 30 { print }')
  echo "Showing up to 30 warning events."
  printf '%s\n' "$shown"
}

check_describe_pod() {
  local lines
  guide_heading "Pod details"
  echo "What this check is: the full description of one pod, including the Events at the bottom."
  if [[ -z "$TARGET_NS" || -z "$TARGET_POD" ]]; then
    echo "Skipped. Run the guide again and enter the namespace and the pod name."
    return 0
  fi
  if ! guide_valid_k8s_name "$TARGET_NS" || ! guide_valid_k8s_name "$TARGET_POD"; then
    echo "Skipped. Use the names Kubernetes shows, for example kubeflow and pipeline-abc-123."
    return 0
  fi
  echo "Pod: ${TARGET_NS}/${TARGET_POD}"
  kube_capture describe pod -n "$TARGET_NS" "$TARGET_POD"
  if (( KUBE_STATUS != 0 )); then
    explain_kube_error "$KUBE_ERR"
    return 0
  fi
  lines=$(printf '%s\n' "$KUBE_OUT" | wc -l | guide_trim_pipe)
  if (( lines > 220 )); then
    echo "Showing the last 120 lines so the Events stay on screen."
    printf '%s\n' "$KUBE_OUT" | tail -n 120 | redact_stream
  else
    printf '%s\n' "$KUBE_OUT" | redact_stream
  fi
}

guide_trim_pipe() {
  guide_trim "$(cat)"
}

redact_stream() {
  sed -E 's/([Aa]uthorization:[[:space:]]*)[^[:space:]]+/\1[redacted]/g; s/([Pp]assword|[Tt]oken|[Ss]ecret)(["=:[:space:]]+)[^[:space:]]+/\1\2[redacted]/g'
}

check_last_logs() {
  guide_heading "Pod logs"
  echo "What this check is: the last log lines from the container, and from the previous crash when one exists."
  if [[ -z "$TARGET_NS" || -z "$TARGET_POD" ]]; then
    echo "Skipped. Run the guide again and enter the namespace and the pod name."
    return 0
  fi
  if ! guide_valid_k8s_name "$TARGET_NS" || ! guide_valid_k8s_name "$TARGET_POD"; then
    echo "Skipped. Use the names Kubernetes shows, for example kubeflow and pipeline-abc-123."
    return 0
  fi
  echo "Current log for ${TARGET_NS}/${TARGET_POD}:"
  kube_capture logs -n "$TARGET_NS" "$TARGET_POD" --tail=80
  if (( KUBE_STATUS != 0 )); then
    explain_kube_error "$KUBE_ERR"
  else
    printf '%s\n' "$KUBE_OUT" | redact_stream
  fi
  echo
  echo "Previous container log, if the pod has restarted:"
  kube_capture logs -n "$TARGET_NS" "$TARGET_POD" --previous --tail=80
  if (( KUBE_STATUS != 0 )); then
    echo "No previous container log is available."
  else
    printf '%s\n' "$KUBE_OUT" | redact_stream
  fi
}

check_listen_ports() {
  local out tool p state meaning
  guide_heading "Ports on this machine"
  echo "What this check is: whether this machine is listening on ports Rancher and Kubernetes use."
  echo "This is only the machine where you ran the guide. A jump host often listens on none of them."
  if command -v ss >/dev/null 2>&1; then
    tool="ss"
    out=$(ss -lnt 2>&1 || true)
  elif command -v netstat >/dev/null 2>&1; then
    tool="netstat"
    out=$(netstat -lnt 2>&1 || true)
  else
    echo "ss and netstat are not installed, so listening ports were not listed."
    return 0
  fi
  echo "Read with ${tool}."
  port_line 443 "web pages, including Rancher and ingress" "$out"
  port_line 80 "web pages without TLS" "$out"
  port_line 6443 "Kubernetes API" "$out"
  port_line 9345 "RKE2 supervisor API, on an RKE2 control-plane machine" "$out"
  port_line 10250 "kubelet, on a node" "$out"
  port_line 2379 "etcd, on a control-plane machine" "$out"
  port_line 8472 "overlay network, when the cluster uses Flannel VXLAN" "$out"
  port_line 4789 "overlay network, another common VXLAN port" "$out"
}

port_line() {
  local port="$1" meaning="$2" out="$3"
  if printf '%s\n' "$out" | grep -E -q ":${port}([^0-9]|$)"; then
    echo "Listening: ${port} (${meaning})."
  else
    echo "No listener on this machine: ${port} (${meaning})."
  fi
}

check_rancher_status() {
  local raw
  guide_heading "Rancher pods"
  echo "What this check is: pods in the Rancher namespaces named in guide.conf (${RANCHER_NS})."
  load_pod_cache || return 0
  raw=$(pods_for_namespaces "$RANCHER_NS")
  summarize_pods "Rancher namespaces" "$raw" "rancher"
}

check_kubeflow_pods() {
  local raw
  guide_heading "Kubeflow pods"
  echo "What this check is: pods in the Kubeflow namespaces named in guide.conf (${KUBE_NS})."
  load_pod_cache || return 0
  raw=$(pods_for_namespaces "$KUBE_NS")
  summarize_pods "Kubeflow namespaces" "$raw" ""
}

check_kubeflow_pipelines() {
  local ns name phase
  local fail_n=0 run_n=0 ok_n=0 other_n=0
  local fail_lines=""
  guide_heading "Kubeflow pipeline runs"
  echo "What this check is: pipeline runs stored as Argo workflows. Failed, Error, and Pending are listed. Running and Succeeded are counted."
  kube_capture get workflows.argoproj.io -A -o "go-template=${FLOW_TEMPLATE}"
  if (( KUBE_STATUS != 0 )); then
    if [[ "$KUBE_ERR" == *"resource type"* || "$KUBE_ERR" == *"NotFound"* ]]; then
      echo "Pipeline runs were not listed. Kubeflow Pipelines is not installed here, or this login cannot read workflows."
      return 0
    fi
    explain_kube_error "$KUBE_ERR"
    return 0
  fi
  if [[ -z "$(guide_trim "$KUBE_OUT")" ]]; then
    echo "No pipeline runs were returned."
    return 0
  fi
  while IFS=$'\t' read -r ns name phase || [[ -n "$ns" ]]; do
    [[ -z "$ns" ]] && continue
    phase=$(guide_trim "$phase")
    case "$phase" in
      Succeeded) ok_n=$((ok_n + 1)) ;;
      Running) run_n=$((run_n + 1)) ;;
      Failed|Error|Pending)
        fail_n=$((fail_n + 1))
        SEEN_WORKFLOW=1
        if (( fail_n <= 40 )); then
          fail_lines="${fail_lines}  ${ns}/${name}  ${phase}"$'\n'
        fi
        ;;
      *)
        other_n=$((other_n + 1))
        ;;
    esac
  done <<< "$KUBE_OUT"
  echo "Succeeded: ${ok_n}. Still running: ${run_n}. Failed, Error, or Pending: ${fail_n}. Other: ${other_n}."
  if (( fail_n > 0 )); then
    echo "Runs that need attention:"
    printf '%s' "$fail_lines"
    if (( fail_n > 40 )); then
      echo "  ... and $((fail_n - 40)) more."
    fi
  fi
  if (( run_n > 0 )); then
    echo "A step that looks stuck on screen is often still Running. Match the run name to a pod and open the pipeline guide."
  fi
}

check_kubeflow_notebooks() {
  local ns name ready n=0 bad=0
  local lines=""
  guide_heading "Kubeflow notebooks"
  echo "What this check is: notebook objects. A notebook that is not Ready will not open in the browser."
  kube_capture get notebooks.kubeflow.org -A -o "go-template=${NOTEBOOK_TEMPLATE}"
  if (( KUBE_STATUS != 0 )); then
    if [[ "$KUBE_ERR" == *"resource type"* || "$KUBE_ERR" == *"NotFound"* ]]; then
      echo "Notebooks were not listed. The Kubeflow notebook API is not installed here, or this login cannot read it."
      return 0
    fi
    explain_kube_error "$KUBE_ERR"
    return 0
  fi
  if [[ -z "$(guide_trim "$KUBE_OUT")" ]]; then
    echo "No notebooks were returned."
    return 0
  fi
  while IFS=$'\t' read -r ns name ready || [[ -n "$ns" ]]; do
    [[ -z "$ns" ]] && continue
    ready=$(guide_trim "$ready")
    n=$((n + 1))
    if [[ "$ready" != "True" ]]; then
      bad=$((bad + 1))
      SEEN_NOTEBOOK=1
      if [[ -z "$ready" ]]; then
        ready="not reported"
      fi
      if (( bad <= 40 )); then
        lines="${lines}  ${ns}/${name}  Ready=${ready}"$'\n'
      fi
    fi
  done <<< "$KUBE_OUT"
  echo "Notebooks: ${n}. Not Ready: ${bad}."
  if (( bad > 0 )); then
    printf '%s' "$lines"
    echo "Match the notebook name to a pod in that namespace. The pod status says whether the page failed on an image, a volume, or a crash."
  fi
}

check_image_pulls() {
  local ns name phase reason filtered=""
  guide_heading "Image pulls"
  echo "What this check is: pods that cannot fetch their container image. In an air-gapped cluster this is usually the local registry, the tag, or the node's registry mirror."
  load_pod_cache || return 0
  while IFS=$'\t' read -r ns name phase reason || [[ -n "$ns" ]]; do
    [[ -z "$ns" ]] && continue
    case "$reason" in
      *ImagePull*|*ErrImage*|*InvalidImage*|*ImageInspect*)
        filtered="${filtered}${ns}"$'\t'"${name}"$'\t'"${phase}"$'\t'"${reason}"$'\n'
        ;;
    esac
  done <<< "$POD_CACHE"
  if [[ -z "$filtered" ]]; then
    echo "No pods are waiting on an image pull."
    return 0
  fi
  summarize_pods "Image pull failures" "$filtered" ""
}

check_cert_status() {
  local f found=0 end
  guide_heading "Certificates"
  echo "What this check is: whether a local cluster certificate is expired or inside 30 days of expiry, then cert-manager certificates if that API exists."
  echo "Files are read only when this user can read them. A jump host often has none of these paths."
  for f in \
    /var/lib/rancher/rke2/server/tls/server-ca.crt \
    /var/lib/rancher/k3s/server/tls/server-ca.crt \
    /etc/kubernetes/pki/ca.crt
  do
    if [[ -r "$f" ]]; then
      found=1
      if ! command -v openssl >/dev/null 2>&1; then
        echo "${f} is readable, and openssl is not installed, so the date was not checked."
        continue
      fi
      end=$(openssl x509 -in "$f" -noout -enddate 2>/dev/null || true)
      if openssl x509 -in "$f" -noout -checkend 0 >/dev/null 2>&1; then
        if openssl x509 -in "$f" -noout -checkend 2592000 >/dev/null 2>&1; then
          echo "${f} is valid for at least 30 more days. ${end}"
        else
          echo "${f} is valid today and expires within 30 days. ${end}"
        fi
      else
        echo "${f} is expired. ${end}"
      fi
    elif [[ -e "$f" ]]; then
      found=1
      echo "${f} exists and is not readable by this user."
    fi
  done
  if (( found == 0 )); then
    echo "No local control-plane certificate file was visible to this user."
  fi
  echo
  echo "cert-manager certificates:"
  kube_capture get certificates.cert-manager.io -A -o "go-template=${CERT_TEMPLATE}"
  if (( KUBE_STATUS != 0 )); then
    if [[ "$KUBE_ERR" == *"resource type"* || "$KUBE_ERR" == *"NotFound"* ]]; then
      echo "cert-manager certificates are not installed here, or this login cannot read them."
      return 0
    fi
    explain_kube_error "$KUBE_ERR"
    return 0
  fi
  if [[ -z "$(guide_trim "$KUBE_OUT")" ]]; then
    echo "No cert-manager certificates were returned."
    return 0
  fi
  printf '%s\n' "$KUBE_OUT" | awk -F '\t' 'NF >= 1 && $1 != "" { printf "%s/%s  notAfter=%s  Ready=%s\n", $1, $2, ($3 == "" ? "unknown" : $3), ($4 == "" ? "not reported" : $4) }'
}

run_check() {
  case "$1" in
    node_status) check_node_status ;;
    unhealthy_pods) check_unhealthy_pods ;;
    recent_warnings) check_recent_warnings ;;
    describe_pod) check_describe_pod ;;
    last_logs) check_last_logs ;;
    listen_ports) check_listen_ports ;;
    rancher_status) check_rancher_status ;;
    kubeflow_pods) check_kubeflow_pods ;;
    kubeflow_pipelines) check_kubeflow_pipelines ;;
    kubeflow_notebooks) check_kubeflow_notebooks ;;
    image_pulls) check_image_pulls ;;
    cert_status) check_cert_status ;;
    *)
      echo "The check '$1' is not built into the guide."
      echo "Recorded notes still print. A new kind of cluster read has to be added to the guide once, and after that markdown files can use it by name."
      ;;
  esac
}

guide_suggest() {
  local id="$1" i
  if ! i=$(guide_index_by_id "$id"); then
    return 0
  fi
  printf 'Open "%s" under %s.\n' "${RB_MENU[$i]}" "$(guide_label_for_area "${RB_AREA[$i]}")"
}

write_hints() {
  local n=0
  if (( SEEN_NOTREADY )); then
    guide_suggest node-not-ready
    n=1
  fi
  if (( SEEN_CRASH )); then
    guide_suggest crash-loop
    n=1
  fi
  if (( SEEN_IMAGE )); then
    guide_suggest image-or-cert
    n=1
  fi
  if (( SEEN_WORKFLOW )); then
    guide_suggest kubeflow-pipeline-stuck
    n=1
  fi
  if (( SEEN_NOTEBOOK )); then
    guide_suggest kubeflow-notebook
    n=1
  fi
  if (( SEEN_RANCHER )); then
    guide_suggest rancher-ui
    n=1
  fi
  if (( n == 0 )); then
    echo "No standard guide matched these results. A symptom the team has recorded still appears on the menu under the words they wrote."
  fi
}

write_symptom_body() {
  local id="$1" i file n=0 c
  if ! i=$(guide_index_by_id "$id"); then
    echo "No guide is recorded with id ${id}."
    return 0
  fi
  file="${RB_FILE[$i]}"
  echo "Guide: ${file#"$GUIDE_ROOT"/}"
  echo "Recorded: ${RB_FOUND[$i]}"
  echo "Symptom: ${RB_MENU[$i]}"
  guide_heading "What this looks like"
  guide_print_section "$file" "What this looks like"
  guide_checks_of "$i"
  local -a todo=()
  while (( n < ${#GUIDE_PARTS[@]} )); do
    todo[${#todo[@]}]="${GUIDE_PARTS[$n]}"
    n=$((n + 1))
  done
  if (( ${#todo[@]} == 0 )); then
    guide_heading "Checks"
    echo "This finding has no cluster checks. The notes below are what the team recorded."
  fi
  n=0
  while (( n < ${#todo[@]} )); do
    c="${todo[$n]}"
    run_check "$c"
    n=$((n + 1))
  done
  guide_heading "What we found"
  guide_print_section "$file" "What we found"
  guide_heading "What to do"
  guide_print_section "$file" "What to do"
  guide_heading "When to stop"
  guide_print_section "$file" "When to stop"
}

write_scan() {
  echo "Short look: machines, pods that need attention, warning events, Rancher pods, and Kubeflow pipeline runs."
  check_node_status
  check_unhealthy_pods
  check_recent_warnings
  check_rancher_status
  check_kubeflow_pipelines
  guide_heading "What to open next"
  write_hints
}

write_footer() {
  local id="$1"
  guide_heading "Handoff"
  echo "Restarting nodes, deleting pods, and changing configuration are decisions for the cluster owner."
  echo "Evidence file: ${REPORT_FILE}"
  if [[ "$id" != "__scan__" ]]; then
    echo "Give this file to the cluster owner with the symptom you chose."
  fi
}

guide_write_report() {
  local id="$1" outfile="$2"
  TARGET_NS="${3:-}"
  TARGET_POD="${4:-}"
  REPORT_FILE="$outfile"
  POD_CACHE=""
  POD_CACHE_STATUS=0
  POD_CACHE_TRIED=0
  SEEN_CRASH=0
  SEEN_IMAGE=0
  SEEN_NOTREADY=0
  SEEN_WORKFLOW=0
  SEEN_NOTEBOOK=0
  SEEN_RANCHER=0
  {
    write_banner
    echo
    if [[ "$id" == "__scan__" ]]; then
      echo "Path: I am not sure. Look around."
      write_scan
    else
      write_symptom_body "$id"
    fi
    write_footer "$id"
  } > "$outfile"
}

guide_context_line() {
  local ctx
  if ! command -v kubectl >/dev/null 2>&1; then
    printf '%s\n' "kubectl is not installed on this machine."
    return 0
  fi
  ctx=$(kubectl config current-context 2>/dev/null || true)
  if [[ -n "$ctx" ]]; then
    printf '%s\n' "Cluster context: ${ctx}"
  else
    printf '%s\n' "kubectl has no current context for this user."
  fi
}
