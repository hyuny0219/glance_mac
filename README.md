# Glance

> 메뉴바에서 Mac 상태를 한눈에.

macOS 메뉴바에 CPU · 온도 · 메모리 · 디스크 · 네트워크(Wi-Fi/Ethernet) · 배터리 · 블루투스 상태를 보여주고, 제어 센터처럼 Wi-Fi · 블루투스 · AirDrop · 다크 모드 · 화면 미러링 · 밝기 · 음량 · 음악 재생을 바로 조작하는 상주 앱입니다.
Dock 아이콘 없이 메뉴바에만 나타나고, 클릭하면 제어 센터 스타일 패널이 열립니다.

![메뉴바 (아이콘과 게이지)](docs/screenshots/menubar.png)

<p>
  <img src="docs/screenshots/home.png" width="376" alt="패널 홈: 제어 센터와 시스템 모니터">
  <img src="docs/screenshots/cpu.png" width="376" alt="CPU 상세">
</p>

<details>
<summary>더 보기: 메모리 · 온도 · 네트워크 · 배터리 · 디스플레이 · 설정</summary>

<p>
  <img src="docs/screenshots/memory.png" width="376" alt="메모리 상세">
  <img src="docs/screenshots/temperature.png" width="376" alt="온도 상세">
</p>
<p>
  <img src="docs/screenshots/network.png" width="376" alt="네트워크 상세: Wi-Fi 켜기/끄기와 주변 네트워크 목록">
  <img src="docs/screenshots/battery.png" width="376" alt="배터리 상세">
</p>
<p>
  <img src="docs/screenshots/display.png" width="376" alt="디스플레이 상세: 밝기 · 다크 모드 · 연결된 디스플레이">
  <img src="docs/screenshots/settings.png" width="420" alt="설정 창">
</p>
</details>

<sub>스크린샷: macOS 26 (Apple M5 Pro). Wi-Fi 이름과 IP는 가림 처리했습니다(`RM_PRIVACY=1`).</sub>

## 빌드 / 실행

Xcode 없이 Command Line Tools(`swiftc`)만으로 빌드합니다. macOS 14 이상.

```sh
./build.sh            # build/Glance.app 생성
./build.sh run        # 빌드 후 실행
./build.sh install    # ~/Applications 에 설치 후 실행
./build.sh dump       # UI 없이 모든 수집값을 터미널에 출력 (점검용)
```

처음 한 번 `./build.sh cert`로 이 Mac 전용 서명 인증서를 만들어 두면, 다시 빌드해도 손쉬운 사용 · 블루투스 · 자동화 · 위치 권한이 유지됩니다. (임시 서명은 빌드마다 서명이 바뀌어 macOS가 권한을 새 앱 기준으로 다시 묻습니다.)

`build/Glance.app/Contents/MacOS/Glance --snapshot <dir>` 로 메뉴바 라벨과 팝오버를 PNG로 렌더링할 수 있습니다.
`~/Applications/Glance.app/Contents/MacOS/Glance --login-item on|off|status` 로 터미널에서 로그인 시 자동 실행을 켜고 끌 수 있습니다.

## 표시 항목

| 항목 | 내용 | 데이터 출처 |
|---|---|---|
| CPU | 전체/사용자/시스템 사용률, 코어별 막대, 60샘플 그래프 | `host_processor_info` |
| CPU 온도 | SoC 다이 센서 평균/최고, SSD 온도 | IOKit HID 온도 센서 (비공개 심볼을 런타임에 로드, 루트 권한 불필요) |
| 메모리 | 사용량(앱+와이어드+압축, 활성 상태 보기와 동일 기준), 메모리 압력, 스왑 | `host_statistics64`, `sysctl` |
| 디스크 | 내장/외장 볼륨 사용량, 읽기/쓰기 속도 | `URLResourceValues`, IOKit `IOBlockStorageDriver` |
| 네트워크 | 전체 ↓/↑ 속도 그래프, Wi-Fi(SSID·신호·채널·대역·규격·전송속도·IP), Wi-Fi 켜기/끄기와 주변 네트워크 선택·연결, 연결된 Ethernet(링크 속도·IP) | `sysctl NET_RT_IFLIST2`(64비트 카운터), SystemConfiguration, CoreWLAN |
| 배터리 | 잔량, 충전 상태, 남은 시간, 성능(최대 용량), 사이클, 배터리 온도, 충·방전 W, 어댑터 W | `IOPowerSources`, `AppleSmartBattery` |
| 블루투스 | 전원 상태, 연결된 기기와 배터리(AirPods L/R/케이스 포함), 연결 가능한(페어링된) 기기 목록과 클릭 연결 | `system_profiler SPBluetoothDataType -json` (10초 주기, 별도 권한 불필요), 연결은 IOBluetooth (첫 연결 시 블루투스 권한 요청) |

## 제어 센터

| 항목 | 동작 | 방법 |
|---|---|---|
| Wi-Fi · 블루투스 | 동그란 아이콘을 누르면 켜기/끄기, 이름을 누르면 상세(네트워크 선택 · 기기 연결 · 새 기기 페어링) | CoreWLAN, IOBluetooth (전원은 비공개 함수 `IOBluetoothPreferenceSetControllerPowerState`) |
| AirDrop | 현재 받기 모드 표시, 누르면 AirDrop 창 열기 (받기 모드 변경용 공개 API 없음) | `com.apple.sharingd` 설정 읽기 |
| 다크 모드 | 켜기/끄기 | SkyLight 비공개 함수 |
| 화면 미러링 | 누르면 macOS 제어 센터의 화면 미러링 기기 목록(AirPlay · 외장 디스플레이)을 바로 엽니다. 디스플레이 상세 페이지에서는 외장 디스플레이 미러링을 켜고 끌 수 있습니다 | 손쉬운 사용 API로 제어 센터의 버튼을 대신 누름 (첫 사용 시 손쉬운 사용 권한 필요). AirPlay 미러링용 공개 API는 없음 |
| 잠자기 방지 | 켜 두면 화면이 꺼지지 않음 (`caffeinate -d`와 같음, Glance 종료 시 해제) | IOKit 전원 관리 |
| 디스플레이 | 내장 디스플레이 밝기 슬라이더 | DisplayServices 비공개 함수 |
| 사운드 | 음량 슬라이더, 아이콘으로 음소거, 상세에서 출력 기기 선택 | CoreAudio |
| 새 블루투스 기기 | 블루투스 페이지를 열면 주변 기기를 검색하고, 누르면 페어링합니다. PIN 입력 · 번호 확인 · 키보드 암호 입력 요청은 목록 안에서 처리하고, 페어링 후 바로 연결합니다 | IOBluetooth `IOBluetoothDeviceInquiry`(Classic + LE 검색), `IOBluetoothDevicePair` |
| 지금 재생 중 | 항상 표시. 음악 앱 · Spotify는 곡 정보와 앨범 아트를 보여 주고 Apple Events로 제어합니다. 그 밖의 앱은 소리를 내는 앱의 이름 · 아이콘을 보여 주고(일시 정지해도 유지), 키보드 미디어 키로 제어합니다. 브라우저는 재생 중인 탭 제목을, ‘Apple Events의 JavaScript 허용’을 켜면 사이트가 제공하는 작품 제목 · 채널(Media Session)과 실제 재생 상태까지 보여 줍니다 | 재생 앱은 CoreAudio 프로세스 목록(macOS 14.2+), 탭 정보는 Safari · Chrome 계열 Apple Events(브라우저별 자동화 권한), 미디어 키는 손쉬운 사용 권한. macOS 15.4부터 시스템 전체 Now Playing 정보는 일반 앱에 막혀 있습니다 |
| 클램쉘 | 덮개를 닫아도 잠자지 않게 켜기/끄기 (외장 모니터 없이도). 켜 두면 유휴 잠자기도 멈추니 가방에 넣기 전에 꺼야 합니다 | `pmset -a disablesleep 1/0`. 처음 한 번 관리자 암호로 `/etc/sudoers.d/glance`(이 두 명령만 암호 없이 허용, `visudo`로 검사 후 설치)를 두고, 이후에는 Touch ID로 확인한 뒤 `sudo -n`으로 실행합니다. 규칙은 설정 창에서 제거할 수 있습니다 |

비공개 함수는 실행 중에 찾아서 쓰므로, 이후 macOS에서 사라지면 해당 컨트롤만 비활성화됩니다.

## 화면 구성

- **패널**: 메뉴바 아이콘을 누르면 아이콘 바로 아래에 제어 센터 스타일 패널이 열립니다 (macOS 26은 Liquid Glass, 이전 버전은 반투명 재질).
  - 상단: 제어 센터 (연결 · 다크 모드 · 화면 미러링 · 디스플레이 · 사운드 · 음악)
  - 큰 모듈: CPU · 메모리 / 넓은 모듈: 네트워크 / 작은 모듈: 디스크 · 온도 · 배터리
  - 모듈을 누르면 상세 페이지로 전환, `‹` 또는 Esc로 돌아오기. 긴 목록은 화면 높이에 맞춰 스크롤
  - 바깥 클릭 · 다른 앱 전환 · Esc로 닫힘
- **메뉴바 표시 방식**: 아이콘만 / 아이콘과 숫자 / 아이콘과 게이지(CPU·메모리·디스크·온도는 막대, 네트워크·블루투스는 숫자) / 두 줄 상세. 노치에 걸리면 뒤쪽 항목부터 자동으로 숨김

## 설정 (패널 하단 "Glance 설정…")

- 메뉴바 표시 방식과 표시 항목
- 갱신 주기 1 / 2 / 5초 (기본 2초)
- 로그인 시 자동 실행

## 참고

- **CPU 온도**: Apple Silicon에는 공개 온도 API가 없어 Stats·powermetrics와 같은 HID 센서를 읽습니다. 표시값은 SoC 다이(CPU/GPU 클러스터) 센서의 평균·최고값입니다. 향후 macOS에서 센서가 바뀌면 온도 줄이 자동으로 숨겨집니다.
- 배터리가 없는 Mac(데스크톱)에서는 배터리 섹션이 표시되지 않습니다.
- **Wi-Fi 이름(SSID)**: macOS 14부터 위치 권한이 있어야 SSID를 알려줍니다. 팝오버의 "SSID 표시하기" 링크로 권한을 요청할 수 있고, 위치 정보 자체는 사용하지 않습니다.
- 앱은 ad-hoc 서명입니다. 다시 빌드하면 서명이 바뀌어 위치 · 손쉬운 사용 권한을 다시 요청할 수 있습니다. 손쉬운 사용 목록에 Glance가 이미 있는데 동작하지 않으면 목록에서 지웠다가 다시 추가하세요.
- 평소 점유: CPU 약 1%, 메모리 약 55MB (2초 주기 기준).

## 개발용 환경변수

| 변수 | 용도 |
|---|---|
| `RM_DEBUG=1` | 메뉴바 노치 배치 · 패널 열기/닫기 로그 |
| `RM_DEBUG_OPEN_PANEL=1` 또는 `=cpu` 등 | 실행 후 패널을 자동으로 열기 (상세 페이지 지정 가능) |
| `RM_DEBUG_OPEN_DELAY=<초>` | 위 자동 열기까지 대기 시간 (그래프 기록을 채울 때) |
| `RM_DEBUG_OPEN_SETTINGS=1` | 실행 후 설정 창 열기 |
| `RM_DEBUG_BACKDROP=1` | 패널 뒤에 그라데이션 배경 창 (스크린샷에 다른 앱 내용이 비치지 않게) |
| `RM_PRIVACY=1` | Wi-Fi 이름(주변 네트워크 포함) · IP 가리기 |
| `RM_DEBUG_MAX_HEIGHT=<pt>` | 화면 높이가 작은 상황 재현 (상세 페이지 스크롤 확인) |
| `RM_DEBUG=1` + `RM_DEBUG_JS=<파일>` | 브라우저 미디어 정보를 읽을 때 기본 스크립트 대신 파일의 JavaScript를 실행 (사이트 구조 확인용, 결과는 로그에 출력) |
| `RM_DEBUG_NOTCH_MAX_X=<x>` | 노치 위치를 가정해 메뉴바 자동 축소 확인 |

