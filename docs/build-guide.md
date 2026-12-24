# IBM Concert 데모 환경 구축 가이드

## 1. OS 선정

- **선택:** RHEL 9 (x86_64), 9.8 기준으로 작성
- **이유**
  - IBM Concert 3.1.x의 VM 설치 공식 지원 OS (RHEL 9 이상)
  - 개발·테스트용은 무료 구독 사용 가능 (운영 환경에는 사용 불가)
- **참고:** [IBM Concert VM 요구사항](https://www.ibm.com/docs/en/concert/3.1.x?topic=planning-system-requirements-vm), [RHEL for Business Developers](https://developers.redhat.com/products/rhel/business)

## 2. 선수작업: VM 구성

VMware에 아래 사양으로 VM을 만들고 OS를 설치한다.

### 1) VM구성, OS설치
- **사양:** 16코어, 메모리 32GB, 디스크 256GB (시험 환경 기준)
- **CPU:** x86_64-v3 지원 필수
- **파티션**: 수동 설정을 선택한 후 추천으로 boot, swap은 유지, /home과 /은 삭제하고, /을 다시 생성하여 디스크 잔량 전체 xfs로 지정
- **OS 설치 옵션:** 최소 설치(Minimal Install) + 추가 소프트웨어 "표준(Standard)"
- 설치 과정에서 설정
  - root 패스워드 설정
  - 일반 사용자 계정 추가, 패스워드 설정

### 2) 네트워크 및 SSH 연결

VM 콘솔에서 실행한다. `인터페이스`는 ```nmcli con show```에서 확인한 연결 이름으로 바꾼다.

```bash
nmcli con show
sudo nmcli con mod <인터페이스> ipv4.method manual ipv4.addresses <IP>/<프리픽스> ipv4.gateway <게이트웨이> ipv4.dns <DNS>
sudo nmcli con mod <인터페이스> connection.autoconnect yes
sudo nmcli con up <인터페이스>
```

- 예시 - 설정 명령
```
nmcli con mod ens33 ipv4.method manual ipv4.addresses 192.168.100.100/24 ipv4.gateway 192.168.100.1 ipv4.dns 192.168.100.2
```

- ssh 연결 확인
```bash
ssh <계정>@<IP>
```

### 3) OS 사전 설정 및 재부팅

재부팅이 필요한 설정을 몰아서 하고 재부팅한다.

- **redhat 구독 등록:** `dnf` 패키지 설치에 필요
- **NM Cloud Setup 비활성화:** IBM Concert 설치 요구사항. 설치되어 있지 않다는 오류가 나오면 무시
- **SELinux 비활성화:** Concert가 지원하지 않음

```bash
sudo subscription-manager register --username <Red Hat 계정>
sudo systemctl disable nm-cloud-setup.service nm-cloud-setup.timer
sudo grubby --update-kernel ALL --args selinux=0
sudo reboot
```

- 재부팅 후 확인: `Disabled`가 나오면 정상
```bash
getenforce
```

- VM의 ISO 연결을 해제하고 VMware 스냅샷 생성 (재설치할 때 이 시점으로 복원)

## 3. Concert 설치

SSH 접속 후 스크립트 2개를 순서대로 실행한다. 설치 전에 점검 결과와 `params.ini`를 확인할 수 있도록 준비와 설치를 나눴다.

| 스크립트 | 하는 일 | 입력값 | 실패하면 |
|---|---|---|---|
| `setup/01-prepare.sh` | 설치 조건 점검, 방화벽 규칙 추가, 패키지 다운로드와 압축 해제, `params.ini` 생성 | 방화벽 규칙 추가 여부, 접속 주소 (기본값: 서버 IP) | 고치고 다시 실행 |
| `setup/02-install.sh` | 라이선스 동의, 제품 설치, 결과 확인 | 관리자 비밀번호, entitlement key | 로그 확인, 필요하면 스냅샷 복원 |

비밀번호와 entitlement key는 IBM 설치 프로그램이 직접 묻고, 스크립트는 저장하지 않는다.

### 1) 설치 준비

서버에서 다음과 같이 설치준비 스크립트를 받아 실행한다.

```bash
curl -fsSLO https://raw.githubusercontent.com/secuwave/concert/main/setup/01-prepare.sh
sudo bash 01-prepare.sh
```

**작업:** 
- 서버 준비 상태와 네트워크 설정 확인 방화벽 규칙 추가
- Concert 패키지 다운로드
- 설정 파일(`params.ini`) 생성(설치는 안함)

**참고**
- 오류가 있으면 아무것도 바꾸지 않고 멈춘다. 해결한 후 실행한다. 
- 설치 경로: `/data/concert/ibm-concert`
