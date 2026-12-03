#!/usr/bin/env bash
# Numbered, read-only troubleshooting guide for an air-gapped Rancher cluster.
# Symptoms live in runbooks/*.md and appear on the next run without editing this file.
set -o pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [[ ! -f "$ROOT/lib/guide-lib.sh" ]]; then
  echo "Missing $ROOT/lib/guide-lib.sh" >&2
  exit 1
fi
# shellcheck source=lib/guide-lib.sh
source "$ROOT/lib/guide-lib.sh"

usage() {
  cat <<EOF
Usage:
  ./k8s-guide.sh              Choose a symptom from numbered menus
  ./k8s-guide.sh --ui         Open the dialog / whiptail screens
  ./k8s-guide.sh --list       Show the menu the markdown files produce
  ./k8s-guide.sh --show ID    Print one runbook without contacting the cluster
  ./k8s-guide.sh --run ID     Run one runbook's checks

The screen version is ./k8s-guide-ui.sh (dialog, or whiptail if dialog is absent).

Add a symptom by copying runbooks/_template.md to a new file in runbooks/.
The next time the menu is drawn, the new item is there. Newest found: date is first.

Optional, for --run when a guide asks for one pod:
  GUIDE_NAMESPACE=kubeflow GUIDE_POD=my-pod ./k8s-guide.sh --run crash-loop
EOF
}

pause_menu() {
  local _
  if ! guide_tty_ok; then
    return 0
  fi
  printf 'Press Enter to return to the menu. ' >&2
  IFS= read -r _ < /dev/tty || true
  echo >&2
}

read_choice() {
  local choice=""
  if ! guide_tty_ok; then
    echo "This menu needs a terminal. Use --list, --show, or --run." >&2
    return 1
  fi
  printf 'Choice: ' >&2
  if ! IFS= read -r choice < /dev/tty; then
    echo >&2
    return 1
  fi
  printf '%s' "$(guide_trim "$choice")"
}

collect_target() {
  local id="$1"
  COLLECTED_NS="${GUIDE_NAMESPACE:-}"
  COLLECTED_POD="${GUIDE_POD:-}"
  if ! guide_needs_target "$id"; then
    return 0
  fi
  if [[ -n "$COLLECTED_NS" && -n "$COLLECTED_POD" ]]; then
    return 0
  fi
  if ! guide_tty_ok; then
    return 0
  fi
  echo "The next checks can look at one pod. Press Enter to skip those checks." >&2
  if [[ -z "$COLLECTED_NS" ]]; then
    printf 'Namespace: ' >&2
    IFS= read -r COLLECTED_NS < /dev/tty || COLLECTED_NS=""
  fi
  if [[ -z "$COLLECTED_POD" ]]; then
    printf 'Pod name: ' >&2
    IFS= read -r COLLECTED_POD < /dev/tty || COLLECTED_POD=""
  fi
  COLLECTED_NS=$(guide_trim "$COLLECTED_NS")
  COLLECTED_POD=$(guide_trim "$COLLECTED_POD")
}

run_and_show() {
  local id="$1" ns="$2" pod="$3" outfile
  outfile=$(guide_new_evidence_path)
  guide_write_report "$id" "$outfile" "$ns" "$pod"
  cat "$outfile"
  echo
  echo "Saved: $outfile"
}

plain_main_menu() {
  local a=0 n=2
  echo
  echo "Where should we look?"
  echo "  1) I am not sure. Look around."
  while (( a < ${#AREA_IDS[@]} )); do
    printf '  %d) %s (%s)\n' "$n" "$(guide_label_for_area "${AREA_IDS[$a]}")" "$(guide_area_count "${AREA_IDS[$a]}")"
    a=$((a + 1))
    n=$((n + 1))
  done
  echo "  q) Quit"
  echo
  echo "Groups come from the area: line in each runbook. Newest findings are first inside a group."
  PLAIN_CHOICE=$(read_choice) || return 1
}

plain_symptom_menu() {
  local area="$1" i mark n=1 choice
  local -a indexes=()
  echo
  echo "$(guide_label_for_area "$area")"
  echo "Newest findings are first."
  while IFS= read -r i; do
    [[ -z "$i" ]] && continue
    indexes[${#indexes[@]}]="$i"
    mark=""
    if [[ "${RB_PIN[$i]}" == "true" ]]; then
      mark="  [standard]"
    fi
    printf '  %d) %s  %s%s\n' "$n" "${RB_FOUND[$i]}" "${RB_MENU[$i]}" "$mark"
    n=$((n + 1))
  done < <(guide_indexes_for_area "$area")
  echo "  b) Back"
  echo "  q) Quit"
  choice=$(read_choice) || return 1
  if [[ "$choice" == "b" || "$choice" == "B" ]]; then
    PLAIN_CHOICE="back"
    return 0
  fi
  if [[ "$choice" == "q" || "$choice" == "Q" ]]; then
    PLAIN_CHOICE="quit"
    return 0
  fi
  if [[ ! "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#indexes[@]} )); then
    echo "Type a number from the list." >&2
    PLAIN_CHOICE="again"
    return 0
  fi
  PLAIN_CHOICE="${RB_ID[${indexes[$((choice - 1))]}]}"
}

interactive_loop() {
  local choice area_n area symptom
  while true; do
    guide_prepare
    echo
    echo "Kubernetes read-only guide"
    guide_context_line
    echo "This does not change the cluster. ${#RB_ID[@]} recorded symptoms."
    echo "Screen version: ./k8s-guide-ui.sh"
    plain_main_menu || return 0
    choice="$PLAIN_CHOICE"
    if [[ "$choice" == "q" || "$choice" == "Q" ]]; then
      return 0
    fi
    if [[ "$choice" == "1" ]]; then
      COLLECTED_NS=""
      COLLECTED_POD=""
      run_and_show "__scan__" "" ""
      pause_menu
      continue
    fi
    if [[ ! "$choice" =~ ^[0-9]+$ ]]; then
      echo "Type a number from the list, or q to quit." >&2
      pause_menu
      continue
    fi
    area_n=$((choice - 2))
    if (( area_n < 0 || area_n >= ${#AREA_IDS[@]} )); then
      echo "Type a number from the list, or q to quit." >&2
      pause_menu
      continue
    fi
    area="${AREA_IDS[$area_n]}"
    while true; do
      plain_symptom_menu "$area" || return 0
      symptom="$PLAIN_CHOICE"
      if [[ "$symptom" == "back" ]]; then
        break
      fi
      if [[ "$symptom" == "quit" ]]; then
        return 0
      fi
      if [[ "$symptom" == "again" ]]; then
        continue
      fi
      collect_target "$symptom"
      run_and_show "$symptom" "$COLLECTED_NS" "$COLLECTED_POD"
      pause_menu
    done
  done
}

main() {
  local id
  case "${1:-}" in
    -h|--help|help)
      usage
      ;;
    --ui)
      exec "$ROOT/k8s-guide-ui.sh"
      ;;
    --list)
      guide_prepare
      guide_list
      ;;
    --show)
      id="${2:-}"
      if [[ -z "$id" ]]; then
        usage >&2
        exit 1
      fi
      guide_prepare
      guide_show "$id" || exit 1
      ;;
    --run)
      id="${2:-}"
      if [[ -z "$id" ]]; then
        usage >&2
        exit 1
      fi
      guide_prepare
      if ! guide_index_by_id "$id" >/dev/null; then
        echo "No guide with id ${id}. Run ./k8s-guide.sh --list" >&2
        exit 1
      fi
      collect_target "$id"
      run_and_show "$id" "$COLLECTED_NS" "$COLLECTED_POD"
      ;;
    "")
      interactive_loop
      ;;
    *)
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
