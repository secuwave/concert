# concert

IBM Concert 데모 환경을 리눅스에 구축하기 위한 구성 스크립트와 테스트 스크립트를 관리합니다.

> 현재 저장소 기본 구성만 되어 있습니다. 대상 리눅스와 구성 요소가 정해지면 스크립트를 추가합니다.

## 폴더 구조

| 경로 | 용도 |
|---|---|
| `config/env.example` | 환경 변수 견본 |
| `docs/` | 문서 자료 |
| `setup/` | 구성 스크립트 (첫 스크립트와 함께 추가 예정) |
| `tests/` | 테스트 스크립트 (첫 스크립트와 함께 추가 예정) |

`setup/`의 스크립트는 `01-xxx.sh`, `02-xxx.sh`처럼 실행 순서대로 번호를 붙이고, `tests/`에는 같은 번호로 대응하는 테스트를 둡니다.

## 환경 변수 설정

대상 리눅스에서 견본을 복사한 뒤 실제 값을 입력합니다.

```bash
cp config/env.example config/env
chmod 600 config/env
vi config/env
```

`config/env`에는 비밀번호, 라이선스 키, 서버 주소가 들어가므로 커밋하지 않습니다. `.gitignore`에 등록되어 있습니다.

## 줄바꿈

리눅스에서 실행하는 파일이므로 줄바꿈은 LF로 통일합니다. `.gitattributes`와 `.vscode/settings.json`에 설정되어 있습니다.
