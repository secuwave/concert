#!/usr/bin/env bash
# Concert 설치: 라이선스 동의, 제품 설치, 결과 확인
# 사용법: sudo bash 02-install.sh
# 01-prepare.sh를 먼저 실행해야 한다.
set -euo pipefail

BASE_DIR=/data/concert
INSTALL_DIR=$BASE_DIR/ibm-concert
PARAMS=$INSTALL_DIR/etc/params.ini
LOG=$BASE_DIR/02-install-$(date +%Y%m%d-%H%M%S).log
READY_TRIES=${READY_TRIES:-30}   # 접속 확인 횟수 (10초 간격)
MAX_ATTEMPTS=3                   # 시간 초과로 멈췄을 때 설치를 시도하는 총 횟수
WAIT_MINUTES=${WAIT_MINUTES:-60} # 시간 초과 뒤 Pod를 기다리는 최대 시간
WAIT_INTERVAL=${WAIT_INTERVAL:-60}

ok()   { printf '[정상] %s\n' "$*"; }
warn() { printf '[주의] %s\n' "$*"; }
die()  { printf '[오류] %s\n' "$*" >&2; exit 1; }

# confirm 질문: y를 입력해야만 진행한다.
confirm() {
  local answer
  read -r -p "$1 (y/N): " answer || die "입력이 끝나 중단합니다."
  [[ $answer =~ ^[Yy]$ ]]
}

# check_ui 이름 주소: 서버 오류가 아닌 HTTP 응답이 올 때까지 기다린다.
check_ui() {
  local code i
  for (( i = 1; i <= READY_TRIES; i++ )); do
    code=$(curl -ks -o /dev/null -w '%{http_code}' --max-time 10 "$2" || true)
    if [[ $code =~ ^[234] ]]; then
      ok "$1: $2"
      return 0
    fi
    (( i == READY_TRIES )) || sleep 10
  done
  warn "$1: $2 응답 없음 (HTTP $code)"
  return 1
}

# password_problem 비밀번호: IBM 규칙에 어긋나는 점을 출력한다. 문제가 없으면 출력하지 않는다.
password_problem() {
  local LC_ALL=C
  if (( ${#1} < 12 )); then echo "12자 이상이어야 합니다. (입력: ${#1}자)"; fi
  if [[ ! $1 =~ [A-Z] ]]; then echo "대문자가 있어야 합니다."; fi
  if [[ ! $1 =~ [a-z] ]]; then echo "소문자가 있어야 합니다."; fi
  if [[ ! $1 =~ [0-9] ]]; then echo "숫자가 있어야 합니다."; fi
  if [[ ! $1 =~ [^A-Za-z0-9] ]]; then echo "특수문자가 있어야 합니다."; fi
  if [[ $1 =~ [^A-Za-z0-9@%_+.-] ]]; then echo "특수문자는 @ % _ + . - 만 쓸 수 있습니다."; fi
}

# registry_status 키: IBM 레지스트리에 로그인해 HTTP 상태 코드를 출력한다.
# 키가 프로세스 목록에 보이지 않게 표준 입력으로 넘긴다.
registry_status() {
  printf 'user = "cp:%s"\n' "$1" | curl -sS -K - -o /dev/null -w '%{http_code}' --max-time 30 \
    "https://cp.icr.io/oauth/token?service=registry&scope=repository:cp/platform-hub/ibm-solis-core:pull" \
    2>/dev/null || true
}

# unready_pods: 준비되지 않은 Pod를 출력한다. 준비된 컨테이너 수(예: 1/1)까지 본다.
unready_pods() {
  local pods
  pods=$(kubectl get pods -A --no-headers 2>&1) || { printf '%s\n' "$pods"; return 1; }
  awk '{split($3, r, "/")} $4 != "Completed" && ($4 != "Running" || r[1] != r[2])' <<<"$pods"
}

# wait_for_pods: 모든 Pod가 준비될 때까지 기다린다.
wait_for_pods() {
  local pods end=$((SECONDS + WAIT_MINUTES * 60))
  while true; do
    if pods=$(unready_pods) && [[ -z $pods ]]; then
      ok "모든 Pod 준비됨"
      return 0
    fi
    if (( SECONDS >= end )); then
      warn "$WAIT_MINUTES분 동안 준비되지 않은 Pod:"
      printf '%s\n' "$pods"
      return 1
    fi
    printf '%s 준비 중: %s\n' "$(date +%H:%M:%S)" "$(awk '{printf "%s(%s) ", $2, $4}' <<<"$pods")"
    sleep "$WAIT_INTERVAL"
  done
}

(( EUID == 0 )) || die "root 권한이 필요합니다. sudo bash $0 으로 실행하세요."
# RHEL의 sudo는 K3s와 Helm이 설치되는 /usr/local/bin을 PATH에서 뺀다.
export PATH=$PATH:/usr/local/bin
umask 0022

echo "Concert 설치 작업을 수행합니다."

# --- 1. 설치 전 확인 ---
echo
echo "== 1. 설치 전 확인 =="
[[ -x $INSTALL_DIR/bin/setup && -f $PARAMS ]] || die "설치 준비가 되지 않았습니다. 01-prepare.sh를 먼저 실행하세요."
address=$(sed -n 's/^WORKFLOWS_INSTANCE_ADDRESS=//p' "$PARAMS")
[[ -n $address ]] || die "params.ini에 접속 주소가 없습니다. 01-prepare.sh를 다시 실행하세요."
ok "접속 주소: $address"
if [[ -x /usr/local/bin/k3s ]]; then
  warn "이전에 설치한 흔적(K3s)이 있습니다. 입력값 오류로 멈췄다면 계속해도 됩니다."
  confirm "이 상태에서 계속할까요?" || { echo "설치하지 않고 종료합니다."; exit 0; }
fi

# --- 2. 라이선스 ---
echo
echo "== 2. 라이선스 =="
echo "구매한 제품에 해당하는 IBM 라이선스를 읽고 동의해야 설치할 수 있습니다."
echo "  파일: $INSTALL_DIR/license/"
echo "  IBM Concert Software: https://www14.software.ibm.com/cgi-bin/weblap/lap.pl?li_formnum=L-EPPH-Z3EQD9"
echo "  IBM Concert Software Premium: https://www14.software.ibm.com/cgi-bin/weblap/lap.pl?li_formnum=L-PCZD-BS4HRY"
confirm "라이선스에 동의합니까?" || { echo "설치하지 않고 종료합니다."; exit 0; }

# --- 3. 제품 설치 ---
echo
echo "== 3. 제품 설치 =="
while true; do
  read -r -p "관리자 계정 이름 [concertadmin]: " username || die "입력이 끝나 중단합니다."
  username=${username:-concertadmin}
  if [[ $username =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then break; fi
  warn "영문, 숫자, 점(.), 밑줄(_), 하이픈(-)만 쓸 수 있습니다."
done

echo
echo "새로 정할 관리자 비밀번호를 입력하세요. 입력한 값은 화면에 나오지 않습니다."
echo "  12자 이상, 대문자·소문자·숫자·특수문자(@ % _ + . -) 모두 포함"
while true; do
  read -r -s -p "관리자 비밀번호: " password || die "입력이 끝나 중단합니다."
  echo
  problem=$(password_problem "$password")
  if [[ -n $problem ]]; then
    while read -r line; do warn "$line"; done <<<"$problem"
    continue
  fi
  read -r -s -p "한 번 더 입력: " password_again || die "입력이 끝나 중단합니다."
  echo
  if [[ $password == "$password_again" ]]; then break; fi
  warn "두 비밀번호가 다릅니다. 다시 입력하세요."
done

echo
echo "IBM entitlement key를 붙여넣으세요. 관리자 비밀번호가 아니라 IBM에서 발급한 긴 문자열입니다."
while true; do
  read -r -s -p "entitlement key: " key || die "입력이 끝나 중단합니다."
  echo
  key=${key//[[:space:]]/}
  if [[ ! $key =~ ^[A-Za-z0-9._=+/-]+$ ]]; then
    warn "비어 있거나 키에 쓰이지 않는 문자가 있습니다."
    continue
  fi
  status=$(registry_status "$key")
  case $status in
    200) ok "entitlement key 확인 (${#key}자)"; break ;;
    401 | 403) warn "IBM 레지스트리가 키를 거절했습니다. (${#key}자 입력) 키와 다운로드 권한을 확인하세요." ;;
    *)
      warn "키를 확인하지 못했습니다. (HTTP $status)"
      if confirm "확인하지 않고 계속할까요?"; then break; fi
      ;;
  esac
done
echo

# SSH가 끊겨도 설치를 계속한다. 화면 출력은 로그에도 남긴다.
trap '' HUP
(umask 077 && : >"$LOG")
cd "$INSTALL_DIR"
set +e   # 결과를 직접 확인하고, 화면이 끊겨도 멈추지 않는다.
installed=no
for (( attempt = 1; attempt <= MAX_ATTEMPTS; attempt++ )); do
  log_start=$(wc -l <"$LOG")
  # IBM 설치 프로그램이 묻는 두 값을 표준 입력으로 넘긴다.
  printf '%s\n%s\n' "$password" "$key" \
    | ./bin/setup --username="$username" --password --registry_password --license_acceptance=y 2>&1 \
    | tee -a "$LOG"
  rc=${PIPESTATUS[1]}   # 화면 출력(tee)이 아닌 설치 프로그램의 결과
  output=$(tail -n "+$((log_start + 1))" "$LOG")
  if (( rc == 0 )) && [[ $output == *"DEPLOYMENT SUCCESSFUL"* ]]; then
    installed=yes
    break
  fi
  # 시간 초과가 아닌 오류는 다시 해도 같으므로 멈춘다.
  grep -qiE 'did not become ready|did not complete|failure with wait_for_job|Stage .* timeout|timed out|exceeded its progress deadline' <<<"$output" || break
  (( attempt < MAX_ATTEMPTS )) || break
  {
    echo
    warn "준비가 늦어 IBM 설치 프로그램이 멈췄습니다. 준비되면 자동으로 이어서 설치합니다. ($attempt/$MAX_ATTEMPTS)"
    wait_for_pods
  } 2>&1 | tee -a "$LOG"
  (( PIPESTATUS[0] == 0 )) || break
done
set -e
unset password password_again key
if [[ $installed != yes ]]; then
  echo "로그: $LOG"
  echo "IBM 설치 로그: $INSTALL_DIR/logs/"
  die "설치하지 못했습니다. 로그에서 ERROR를 확인하세요."
fi

# --- 4. 결과 확인 ---
{
  echo
  echo "== 4. 결과 확인 =="
  ok "설치 프로그램: DEPLOYMENT SUCCESSFUL"
  failed=0
  check_ui "Concert Protect" "https://$address:12443" || failed=1
  check_ui "Concert Workflows" "https://$address:443" || failed=1
  check_ui "Platform Hub" "https://$address:13443" || failed=1
  if ! pods=$(unready_pods); then
    warn "Pod 상태를 조회하지 못했습니다: $pods"
  elif [[ -z $pods ]]; then
    ok "비정상 Pod 없음"
  else
    warn "아직 준비되지 않은 Pod:"
    printf '%s\n' "$pods"
  fi

  echo
  if (( failed == 0 )); then
    echo "설치를 마쳤습니다. 브라우저에서 위 주소로 접속해 $username 계정으로 로그인하세요."
    echo "자체 서명 인증서를 쓰므로 브라우저에 인증서 경고가 나올 수 있습니다."
  else
    echo "설치는 끝났지만 응답하지 않는 주소가 있습니다. 잠시 뒤 다시 접속해 보세요."
  fi
  echo "로그: $LOG"
} 2>&1 | tee -a "$LOG"
