#!/usr/bin/env bash
# Concert 설치 준비: 설치 조건 점검, 패키지 준비, params.ini 생성
# 사용법: sudo bash 01-prepare.sh
# 여러 번 실행해도 된다. 제품은 설치하지 않는다.
set -euo pipefail

VERSION=v3.1.0.4
PACKAGE=ibm-concert-x86.tar.gz
PACKAGE_URL=https://github.com/IBM/Concert/releases/download/$VERSION/$PACKAGE
PACKAGE_SHA256=4dd4179fe2de87bc0a7797bb1058b86bc6c79b7ab51ca721f5748841b86532dd
BASE_DIR=/data/concert
INSTALL_DIR=$BASE_DIR/ibm-concert
UI_PORTS=(443 12443 13443)
K3S_NETWORKS=(10.42.0.0/16 10.43.0.0/16)

errors=0
ok()   { printf '[정상] %s\n' "$*"; }
warn() { printf '[주의] %s\n' "$*"; }
fail() { printf '[오류] %s\n' "$*"; errors=$((errors + 1)); }
die()  { printf '[오류] %s\n' "$*" >&2; exit 1; }

# at_least 이름 현재값 최소값 권장값 단위
at_least() {
  if (( $2 < $3 )); then
    fail "$1: $2$5 (최소 $3$5)"
  elif (( $2 < $4 )); then
    warn "$1: $2$5 (권장 $4$5)"
  else
    ok "$1: $2$5"
  fi
}

valid_address() {
  local octet='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
  local label='[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?'
  if [[ $1 =~ ^[0-9.]+$ ]]; then
    [[ $1 =~ ^$octet(\.$octet){3}$ ]]
  else
    [[ $1 =~ ^$label(\.$label)+$ ]]
  fi
}

# set_param 파일 이름 값: 항목이 있으면 바꾸고 없으면 추가한다.
set_param() {
  if grep -q "^$2=" "$1"; then
    sed -i "s|^$2=.*|$2=$3|" "$1"
  else
    printf '%s=%s\n' "$2" "$3" >>"$1"
  fi
}

(( EUID == 0 )) || die "root 권한이 필요합니다. sudo bash $0 으로 실행하세요."

script_dir=$(cd "$(dirname "$0")" && pwd)
if [[ -f $script_dir/../config/env ]]; then
  # shellcheck source=/dev/null
  source "$script_dir/../config/env"
fi

# --- 1. 설치 조건 점검 ---
echo "== 1. 설치 조건 점검 =="
os_name=$(. /etc/os-release && echo "$ID $VERSION_ID")
if [[ $os_name == "rhel 9."* ]]; then ok "OS: $os_name"; else warn "OS: $os_name (RHEL 9 기준 스크립트)"; fi

cpu_levels=$(/lib64/ld-linux-x86-64.so.2 --help 2>/dev/null || true)
if [[ $cpu_levels == *"x86-64-v3 (supported"* ]]; then
  ok "CPU: x86-64-v3 지원"
else
  fail "CPU: x86-64-v3 미지원 (VMware의 EVC 설정과 VM 호환성 버전 확인)"
fi
at_least "CPU 코어" "$(nproc)" 8 16 개
# OS가 일부를 예약하므로 32GB VM은 30~31GB로 보인다.
at_least "메모리" "$(awk '/^MemTotal:/ {print int($2 / 1048576)}' /proc/meminfo)" 15 30 GB
at_least "디스크 여유(/var/lib)" "$(df -Pk /var/lib | awk 'NR == 2 {print int($4 / 1048576)}')" 50 115 GB

selinux=$(getenforce 2>/dev/null || echo Disabled)
if [[ $selinux == Disabled ]]; then ok "SELinux: $selinux"; else warn "SELinux: $selinux (공식 지원 대상이 아님)"; fi

if systemctl is-enabled nm-cloud-setup.service nm-cloud-setup.timer 2>/dev/null | grep -x enabled >/dev/null; then
  fail "NM Cloud Setup이 켜져 있음 (끄고 재부팅 필요)"
else
  ok "NM Cloud Setup: 꺼짐"
fi

if subscription-manager identity >/dev/null 2>&1; then ok "RHEL 구독: 등록됨"; else warn "RHEL 구독: 미등록 (dnf 사용 불가)"; fi

# HTTP 오류 응답도 접속은 된 것이므로 정상으로 본다.
for host in github.com get.k3s.io get.helm.sh cp.icr.io; do
  if curl -sS -o /dev/null --connect-timeout 10 --max-time 20 "https://$host/" 2>/dev/null; then
    ok "접속: $host"
  else
    fail "접속 실패: $host"
  fi
done

k3s_installed=no
if [[ -x /usr/local/bin/k3s ]]; then
  k3s_installed=yes
  warn "K3s가 이미 설치되어 있음 (처음부터 다시 하려면 스냅샷 복원)"
else
  for port in "${UI_PORTS[@]}"; do
    if [[ -n $(ss -Hltn "sport = :$port") ]]; then fail "포트 $port 사용 중"; else ok "포트 $port 사용 가능"; fi
  done
fi

(( errors == 0 )) || die "$errors개 항목을 해결한 뒤 다시 실행하세요. 변경한 것은 없습니다."

# --- 2. 방화벽 ---
echo
echo "== 2. 방화벽 =="
if ! systemctl is-active --quiet firewalld; then
  ok "firewalld가 꺼져 있어 설정하지 않음"
else
  rules=()
  for port in "${UI_PORTS[@]}"; do
    firewall-cmd --permanent --query-port="$port/tcp" >/dev/null 2>&1 || rules+=("--add-port=$port/tcp")
  done
  for network in "${K3S_NETWORKS[@]}"; do
    firewall-cmd --permanent --zone=trusted --query-source="$network" >/dev/null 2>&1 \
      || rules+=("--zone=trusted --add-source=$network")
  done
  if (( ${#rules[@]} == 0 )); then
    ok "필요한 규칙이 모두 있음"
  elif [[ $k3s_installed == yes ]]; then
    warn "빠진 규칙이 있지만 K3s 통신이 끊길 수 있어 바꾸지 않음: ${rules[*]}"
  else
    echo "추가할 규칙 (제품 접속 포트, K3s 내부 통신):"
    printf '  %s\n' "${rules[@]}"
    read -r -p "추가할까요? (y/N): " answer || die "입력이 끝나 중단합니다."
    if [[ $answer =~ ^[Yy]$ ]]; then
      for rule in "${rules[@]}"; do
        # shellcheck disable=SC2086  # 규칙 하나에 옵션이 둘일 수 있다.
        firewall-cmd --permanent $rule >/dev/null
      done
      firewall-cmd --reload >/dev/null
      ok "규칙 추가"
    else
      warn "규칙을 추가하지 않음. 설치나 접속이 안 될 수 있음"
    fi
  fi
fi

# --- 3. 패키지 준비 ---
echo
echo "== 3. 패키지 준비 ($VERSION) =="
umask 0022
mkdir -p "$BASE_DIR"
cd "$BASE_DIR"
if [[ -d $INSTALL_DIR ]]; then
  ok "압축이 이미 해제되어 있음: $INSTALL_DIR"
else
  if [[ ! -f $PACKAGE ]] || ! sha256sum --status -c - <<<"$PACKAGE_SHA256  $PACKAGE"; then
    curl -fL --retry 3 -o "$PACKAGE.part" "$PACKAGE_URL" || die "다운로드하지 못했습니다."
    mv "$PACKAGE.part" "$PACKAGE"
    sha256sum --status -c - <<<"$PACKAGE_SHA256  $PACKAGE" || die "패키지의 SHA-256이 다릅니다."
  fi
  ok "패키지 SHA-256 확인"
  # 중간에 끊겨도 불완전한 폴더가 남지 않게 임시 폴더에서 푼다.
  rm -rf "$BASE_DIR/.extract"
  mkdir "$BASE_DIR/.extract"
  tar xzf "$PACKAGE" -C "$BASE_DIR/.extract"
  mv "$BASE_DIR/.extract/ibm-concert" "$INSTALL_DIR"
  rmdir "$BASE_DIR/.extract"
  ok "압축 해제: $INSTALL_DIR"
fi

# --- 4. params.ini 생성 ---
echo
echo "== 4. params.ini 생성 =="
params=$INSTALL_DIR/etc/params.ini
sample=$INSTALL_DIR/etc/sample-params/concert-workflows-vm-quick-start-params.ini
[[ -f $sample ]] || die "견본 파일이 없습니다: $sample"

default_address=${CONCERT_ADDRESS:-}
if [[ -z $default_address && -f $params ]]; then
  default_address=$(sed -n 's/^WORKFLOWS_INSTANCE_ADDRESS=//p' "$params")
fi
if [[ -z $default_address ]]; then
  default_address=$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' || true)
fi
while true; do
  read -r -p "접속 주소 (IP 또는 FQDN) [$default_address]: " address || die "입력이 끝나 중단합니다."
  address=${address:-$default_address}
  if valid_address "$address"; then break; fi
  warn "IP나 FQDN 형식이 아닙니다. 예: 192.168.100.100, concert.example.com"
done
getent hosts "$address" >/dev/null || [[ $address =~ ^[0-9.]+$ ]] || warn "$address 를 DNS에서 찾지 못함"

new_params=$(mktemp)
trap 'rm -f "$new_params"' EXIT
cp "$sample" "$new_params"
set_param "$new_params" INSTALL_VM true
set_param "$new_params" REG_USER cp
set_param "$new_params" IMAGE_REGISTRY_PREFIX cp.icr.io/cp
set_param "$new_params" HUB_IMAGE_REGISTRY_SUFFIX /platform-hub
set_param "$new_params" INSTALL_CONCERT true
set_param "$new_params" CONCERT_IMAGE_REGISTRY_SUFFIX /concert
set_param "$new_params" INSTALL_WORKFLOWS true
set_param "$new_params" WORKFLOWS_INSTANCE_ADDRESS "$address"
set_param "$new_params" INSTALL_DATAAPPS false

if [[ -f $params ]] && cmp -s "$new_params" "$params"; then
  ok "바뀐 값이 없음"
else
  if [[ -f $params ]]; then
    backup=$params.$(date +%Y%m%d-%H%M%S).bak
    cp -p "$params" "$backup"
    ok "이전 파일 백업: $backup"
  fi
  install -m 644 "$new_params" "$params"
  ok "생성: $params"
fi
grep -E '^[A-Z_]+=.' "$params" | sed 's/^/  /'

echo
echo "준비를 마쳤습니다. 위 값을 확인한 뒤 02-install.sh를 실행하세요."
