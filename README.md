# IBM Concert 데모 환경 구축 가이드

IBM Concert Protect와 Workflows(v3.1.0.4)를 설치하는 가이드입니다.

- 예시 IP와 계정은 환경에 맞게 바꿔서 사용합니다.
- 2의 Concert 설치 작업은 2개의 스크립트로 자동 실행합니다.


## 1. 선수작업: VM 구성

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
여기까지 완료했으면 ssh 연결이 가능하다. 작업 계정이 있으면 root로 아래 명령을 실행해 sudo 권한을 준다. 다시 로그인하면 적용된다.

```bash
usermod -aG wheel <계정>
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

여기까지 완료되면 VM인 경우 VMware 스냅샷 생성을 권장 한다. 
- 문제가 생겨 다시 작업할 때 이 시점으로 복원한다.
- 설치가 완료되면 스냅샷은 제거한다.


## 2. Concert 설치

SSH 접속 후 스크립트 2개를 순서대로 실행한다. 설치 전에 점검 결과와 `params.ini`를 확인할 수 있도록 준비와 설치를 나눴다.

| 스크립트 | 하는 일 | 입력값 | 실패하면 |
|---|---|---|---|
| `setup/01-prepare.sh` | 설치 조건 점검, 방화벽 규칙 추가, 패키지 다운로드와 압축 해제, `params.ini` 생성 | 방화벽 규칙 추가 여부, 접속 주소 (기본값: 서버 IP) | 고치고 다시 실행 |
| `setup/02-install.sh` | 라이선스 동의, 제품 설치, 결과 확인 | 관리자 비밀번호, entitlement key | 로그 확인, 필요하면 스냅샷 복원 |

비밀번호와 entitlement key는 스크립트가 설치 전에 확인한 뒤 IBM 설치 프로그램에 넘기고, 파일로 저장하지 않는다.

### 1) 설치 준비

서버에서 다음과 같이 설치준비 스크립트를 받아 실행한다.

```bash
curl -fsSLO https://raw.githubusercontent.com/secuwave/concert/main/setup/01-prepare.sh
sudo bash 01-prepare.sh
```

**작업:** 
- 서버 준비 상태와 네트워크 설정 확인
- 방화벽 규칙 추가
- Concert 패키지 다운로드
- 설정 파일(`params.ini`) 생성(설치는 안함)

**참고**
- 오류가 있으면 아무것도 바꾸지 않고 멈춘다. 해결한 후 실행한다. 
- 설치 경로: `/data/concert/ibm-concert`

### 2) 제품 설치

IBM entitlement key를 준비한 뒤 서버에서 다음과 같이 설치 스크립트를 받아 실행한다.

```bash
curl -fsSLO https://raw.githubusercontent.com/secuwave/concert/main/setup/02-install.sh
sudo bash 02-install.sh
```

**작업:**
- 라이선스 동의, 비밀번호 규칙과 entitlement key 확인
- K3s, Platform Hub, Concert Protect, Workflows 설치
- 접속 주소와 Pod 상태 확인

**참고**
- 관리자 비밀번호는 12자 이상, 대문자·소문자·숫자·특수문자(`@ % _ + . -`)를 모두 포함해야 한다.
- 이미지 다운로드가 늦어 멈추면 준비될 때까지 기다렸다가 자동으로 이어서 설치한다. (최대 3회)
- 로그: `/data/concert/02-install-<시각>.log`
- 접속 주소: Concert Protect `https://<IP>:12443`, Workflows `https://<IP>:443`
