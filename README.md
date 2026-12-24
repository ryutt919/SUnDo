# 루티닝

기본은 로그인 없이 기기 안에서만 동작하는 루틴/투두 앱(Android, 아이폰, Windows, 맥). 홈 화면 위젯에서 앱을 열지 않고 체크하고, 투두는 기기 캘린더와 연동함. v1.5.0부터 원하면 이메일로 로그인해 폰과 Windows PC(미니 창과 트레이)를 Supabase로 동기화함.

## Motivation

- 기존 루틴 앱의 루틴 추적, 신호등 통계, 투두, 회고를 **광고와 결제 제한 없이** 쓰고 싶었음.
- 매번 앱을 여는 비용을 줄이기 위해 **홈 화면 위젯에서 바로 체크**하는 흐름을 목표로 함.
- 소셜, 결제, 계정 동기화는 범위에서 제외함.

## Method

### Architecture

- Flutter 3.47, Dart 3.13. UI(MVVM, `ChangeNotifier`) / Data(service, repository) / Domain(model, use case) 3계층에 `provider`로 의존성을 주입함.
- 저장은 `shared_preferences`의 JSON이며, 위젯과 알람은 같은 저장소를 읽음.
- 위젯은 `home_widget`과 네이티브 Kotlin `AppWidgetProvider`로 구현함. Flutter가 `snapshot` JSON을 쓰면 Kotlin이 `RemoteViews`로 그림.

### Domain Rules

- 달성률 60% 이상 초록, 20% 이상 노랑, 미만 빨강, 쉬는 날 파랑, 오늘 0%는 색 없음.
- 루틴은 **매일 루틴**과 **주간 루틴**으로 나눔. 매일 루틴은 매일, 요일, N일마다, 매월 날짜 반복이고 달성률과 신호등에 들어감.
- 주간 루틴은 루틴마다 주 목표 횟수(1〜7)를 정하고 7일 칸에서 체크함. 달성률에는 넣지 않고 주 단위 진행률로 봄.
- 루틴 모드는 날짜별 이력(`modeFrom`, `modeDeleted`)으로 저장해 과거 통계가 바뀌지 않게 함.

### Widgets

- 오늘의 루틴(매일과 주간), 투두, 주간 신호등, 월간 신호등 4종. 체크 버튼은 64dp이고 위젯 높이에 들어가는 행만 그림.
- 체크하면 Kotlin이 위젯을 **바로** 바꿔 그리고, 저장은 `myroutine://toggle`, `myroutine://toggletodo` URI를 받은 **백그라운드 Dart isolate**가 처리함. 서버와 노션 동기화는 그 뒤에 함.

### Notion Sync

- 설정에서 자기 노션을 연결하고 표를 고르면 할 일의 제목, 날짜, 시간, 완료를 투두와 **양방향**으로 맞춤. 루티닝 계정 로그인이 필요함.
- 같은 항목을 양쪽에서 바꾸면 투두가 이기고, 노션 본문은 건드리지 않음. 자세한 규칙은 [인계 문서](Agent_handoff/05_노션_연동.md) 참조.

### Calendar Sync

- 투두를 **기기 캘린더의 종일/시간 일정**과 양방향으로 맞춤. 시간이 있으면 기본 60분 일정으로 만들고 완료한 투두는 제목 앞에 체크 표시가 붙음.
- 투두별 이벤트 ID와 마지막 제목/일정(날짜와 시간)을 저장해 **세 갈래 비교**(투두, 캘린더, 마지막 값)로 바뀐 쪽을 따라가며 같은 항목을 양쪽에서 바꾸면 투두가 이김. 기존 종일 연결도 같은 ID로 시간 보정함.
- 캘린더에서 바꾼 제목, 날짜, 시간, 완료 표시, 삭제를 반영하고 60일 안의 새 일정(반복 제외)을 투두로 가져옴. 쓰기 가능한 외부 일정은 길이를 유지해 옮길 수 있고, 읽기 전용은 날짜/시간 편집을 막음. 가져온 투두를 지워도 원본 일정은 남음.
- 설정에서 동기화 성공/부분 실패/권한 부족과 마지막 성공 시각을 표시함. 기존 연결의 양쪽 일정이 다르면 자동 보정 대신 확인 방법을 안내함.
- Google 계정 캘린더를 대상으로 고르면 Google Calendar로 자동 동기화됨.
- 자정에는 `AlarmManager`로 위젯 데이터와 알람을 다시 만듦.

## Results

- 단위 및 위젯 테스트 **205건** 통과(v1.10.0, Windows PC). Supabase 기기 간 동기화와 Windows 미니 창, 트레이를 v1.5.0에서 배포함.
- 이전 기준 151건: 반복 규칙, 주간 루틴, 신호등, 백업 복원, 위젯 데이터, 투두 탭, 계획 완료, 캘린더 양방향 동기화를 포함함.
- Android 15 에뮬레이터의 실제 캘린더에서 시간 생성/수정, 종일 전환, 외부 변경 반영, 길이 보존과 중복 방지를 검증함.
- Android 15 에뮬레이터에서 위젯 추가, **앱을 열지 않은 체크**, 자정 갱신, 알림, 타이머 유지, 백업 공유, 태블릿 레이아웃을 확인함.
- 사진 인증, 수치 그래프, 템플릿, 주/월/연 계획(세부 항목과 완료 체크), 주차 회고, 레벨/배지, 다크 모드, 백업 JSON 입출력을 구현함.

## Problems and Solutions

- 위젯과 앱의 동시 저장
  - 두 isolate가 같은 저장소에 써서 한쪽의 체크가 지워질 수 있었음.
  - 쓰기 직전에 디스크 최신값을 다시 읽고, 토글은 최신 상태를 뒤집도록 함.
- 변경 이후 과거 통계가 달라지는 문제
  - 모드를 바꾸거나 루틴을 보관하면 지난 날의 달성률이 소급해서 바뀌었음.
  - 날짜별 모드 이력과 루틴 종료일(`finishedOn`)을 저장해 **날짜 기준으로 계산**함.
- 디스크 쓰기 실패가 조용히 넘어감
  - `setString`이 `false`를 반환해도 메모리 상태만 바뀌어 화면과 저장 내용이 어긋났음.
  - `StorageWriteException`으로 올려 기록 롤백과 타이머 완료 취소가 동작하게 함.
- 백업 가져오기의 부분 적용
  - 형식이 틀린 백업이 기존 데이터를 일부만 덮어쓸 수 있었음.
  - 전체를 먼저 검증하고 저장소별로 되돌리며, 사진은 앱 전용 폴더 안의 파일만 읽고 지움.
- 자정 이후 위젯이 어제 데이터를 표시
  - 암시적 `DATE_CHANGED` 방송은 Android 8 이상의 매니페스트로 받을 수 없었음.
  - `AlarmManager`로 자정 직후 갱신을 예약하고, 데이터 날짜가 오늘이 아니면 새로 만들게 함.
- 위젯 요청 처리 오류
  - URI 호스트가 소문자로 정규화되어 `toggleTodo`가 인식되지 않았음.
  - 요청 이름을 소문자로 통일하고, 수신기는 `exported=false`로 외부 앱의 요청을 막음.
- 알림 예약 한도
  - 갤럭시는 예약 알람 수가 약 500개로 제한됨.
  - 앞으로 14일치, 최대 400개만 예약하고 데이터가 바뀔 때마다 한 번에 하나씩 다시 만듦.

## Limitations

- **Galaxy 실기기에서는 검증하지 못함.** 에뮬레이터 결과만 있음.
- 앱과 위젯이 정확히 같은 순간에 저장하는 경합은 재읽기로 창을 줄였을 뿐 완전히 막지 못함.
- 타이머는 앱 프로세스가 종료되면 사라지고, 앱을 14일 넘게 열지 않으면 알람이 끊김.
- 릴리스 APK는 debug 키로 서명되어 스토어 배포용이 아님.

## How to Run

```
flutter pub get
flutter test
flutter run
flutter build apk --release
```

- 빌드 결과는 `build/app/outputs/flutter-apk/app-release.apk`이며 Releases에도 올려 둠.
- Windows: `flutter run -d windows`, `flutter build windows --release`. 한글이 들어간 경로에서는 MSBuild가 실패하므로 영문 경로에서 빌드함. Releases의 `Routining-<버전>-windows-x64.zip`을 풀고 `my_routine.exe`를 실행하면 미니 창과 트레이로 뜸.
- 설정에서 하루 시작 시각(00:00〜12:00)을 정하고, 투두 시각 알림을 켜고 끔. PC 알림은 루티닝이 켜져 있을 때 울림.
- 위젯은 설정 탭의 "홈 화면 위젯 추가"나 홈 화면 길게 누르기로 추가함.
- `SUnDo-web/`은 이전에 만든 PWA 프로토타입으로, 위젯을 만들 수 없어 Flutter로 옮김.

## 아이폰과 맥

v1.9.0부터 한 코드(루트의 `lib`)로 Android, Windows, 아이폰(`ios/`), 맥(`macos/`)을 모두 빌드함. 이전의 `SUnDo-ios` 사본은 없앴음(git 기록에는 남아 있음). 플랫폼 차이는 `defaultTargetPlatform`으로 나눔.

| 기능 | Android | 아이폰 | Windows | 맥 |
|---|---|---|---|---|
| 동기화, 하루 시작 시각, 시간 휠 | O | O | O | O |
| 알림(루틴, 투두, 아침, 저녁) | 시스템 예약 | 시스템 예약(최대 60개) | 앱이 켜져 있을 때 | 시스템 예약(최대 60개) |
| 홈 화면 위젯 | 앱을 열지 않고 체크 | 누르면 앱이 열림, 쪽 넘김 버튼(iOS 17 이상) | 바탕화면 위젯과 트레이 | 없음 |
| 기기 캘린더 연동 | O | O | 없음 | 없음 |

### 아이폰 설치 (Mac 필요)

1. Xcode와 Flutter 3.47.7을 설치하고 `flutter pub get`
2. `open ios/Runner.xcworkspace`로 Xcode를 열고 Runner와 RoutiningWidget 두 타깃의 Signing에서 Team을 고름(무료 Apple ID는 7일마다 다시 설치, 그 이상은 연 99달러 Apple Developer Program)
3. 두 타깃의 Signing & Capabilities에 App Group `group.com.sundo.myRoutine`이 있는지 확인함
4. 아이폰을 연결하고 `flutter run --release`
5. 홈 화면을 길게 눌러 "편집" > "위젯 추가"에서 루티닝(오늘의 루틴, 투두)을 고름. 중간과 큰 크기만 있음

### 맥 설치

- Releases의 `Routining-<버전>-macos.zip`을 풀어 응용 프로그램 폴더로 옮김. 서명이 없어서 처음에는 앱을 오른쪽 클릭 > "열기"로 한 번 허용함(안 되면 시스템 설정 > 개인정보 보호 및 보안에서 "그래도 열기")
- 직접 빌드: `flutter build macos --release`

### Mac 없이 확인

- `.github/workflows/ios-build.yml`(수동 실행): 분석, 테스트, 서명 없는 아이폰 빌드(위젯 확장 포함), 맥 빌드와 zip 산출물
- `.github/workflows/ios-simulator.yml`(수동 실행): 아이폰 시뮬레이터 통합 테스트, 위젯 Swift 로직 확인, 위젯 렌더링 이미지

## References

- myroutine, https://myroutine.today/ko
