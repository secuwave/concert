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
  warn "이전에 설치한 흔적(K3s)이 있습니다. 깨끗하게 다시 하려면 스냅샷으로 복원하세요."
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
cat <<'GUIDE'

이제 IBM 설치 프로그램이 두 가지를 묻습니다. 입력한 값은 *로 표시됩니다.
  Enter Password          : 새로 정할 관리자 비밀번호
                            12자 이상, 대문자·소문자·숫자·특수문자 포함
                            특수문자는 @ % _ - 를 권장 (공백, 따옴표, $ 등은 제외)
  Enter Registry Password : IBM entitlement key
비밀번호는 한 번만 묻고, 백스페이스로 고칠 수 없습니다.
잘못 입력했으면 Ctrl+C로 중단하고 다시 실행하세요.

GUIDE

# SSH가 끊겨도 설치를 계속한다. 화면 출력은 로그에도 남긴다.
trap '' HUP
(umask 077 && : >"$LOG")
cd "$INSTALL_DIR"
set +e
./bin/setup --username="$username" --password --registry_password --license_acceptance=y 2>&1 \
  | tee -a "$LOG"
rc=${PIPESTATUS[0]}   # 화면 출력(tee)이 아닌 설치 프로그램의 결과
set -e
if (( rc != 0 )) || ! grep -q "DEPLOYMENT SUCCESSFUL" "$LOG"; then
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
  # 실행 중이면 준비된 컨테이너 수(예: 1/1)까지 확인한다.
  if ! pods=$(kubectl get pods -A --no-headers 2>&1); then
    warn "Pod 상태를 조회하지 못했습니다: $pods"
  elif pods=$(awk '{split($3, r, "/")} $4 != "Completed" && ($4 != "Running" || r[1] != r[2])' <<<"$pods") && [[ -z $pods ]]; then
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
