# Windows 빌드와 검증 및 릴리스

## Task Metadata
- **작성 및 갱신 시각**: 2026-12-20 05:15:19 KST
- **사용 모델**: `claude-opus-5-5`
- **사용자 요구사항**: 이전 zip을 Windows PC에서 테스트하고 사용, 필요한 조치를 하고 릴리스까지.
- **버전**: v1.5.0 (폴더 v1.5.0_윈도우_위젯과_기기_동기화, 앱 1.5.0+9)

## 결과
- **릴리스**: [루티닝 v1.5.0](https://github.com/ryutt919/SUnDo/releases/tag/v1.5.0).
- Android 설치 파일 `Routining-1.5.0.apk`, Windows 실행 파일 `Routining-1.5.0-windows-x64.zip`(압축을 풀고 `my_routine.exe` 실행).
- 전체 테스트 160건 통과(1건 건너뜀), 정적 분석 오류와 경고 0, APK 서명은 v1.2.0〜v1.4.1과 동일.

## Windows 개발 환경
| 항목 | 값 |
|---|---|
| OS | Windows 11 Home |
| 작업 폴더 | `Desktop\ryutt_Ti\개발\루티닝`, 빌드용 영문 경로 `C:\Users\kimt9\routining`(디렉터리 정션) |
| Git | 2.56.1 (winget) |
| Flutter | 3.47.7, `C:\Users\kimt9\flutter`(git clone, 사용자 PATH) |
| Visual Studio | 2022 Build Tools, C++ 데스크톱 워크로드 + ATL |
| JDK | Microsoft OpenJDK 17 (JAVA_HOME) |
| Android SDK | `C:\Users\kimt9\Android\Sdk`, platform 36, build-tools 36.0.0 (ANDROID_HOME) |
| 기타 | Windows 개발자 모드 켬, GitHub CLI 로그인 |

## Windows에서 만난 문제와 해결
- **테스트가 MSVC를 요구**: `cnativeapi` 네이티브 자산 빌드 때문에 `flutter test`도 C++ 컴파일러가 필요했다. VS Build Tools 설치로 해결.
- **`atlbase.h` 없음**: `flutter_local_notifications_windows`가 ATL을 쓴다. `Microsoft.VisualStudio.Component.VC.ATL` 추가로 해결.
- **한글 경로 빌드 실패**: MSBuild 사용자 지정 빌드 단계가 `개발\루티닝` 경로를 깨뜨려 `app.dill`을 읽지 못했다. 같은 폴더를 가리키는 영문 정션 `C:\Users\kimt9\routining`에서 빌드하면 성공한다. 테스트는 한글 경로에서도 된다.
- **앱이 실행 중이면 빌드 실패**: 실행 중인 `my_routine.exe`가 자산 파일을 잠근다. 빌드 전에 앱을 종료한다.

## 검증 근거
| 항목 | 결과 | 근거 |
|---|---|---|
| 전체 단위/위젯 테스트 | 160건 통과, 1건 건너뜀 | `flutter test` (건너뛴 1건은 `ROUTINING_LIVE_PASSWORD`가 필요한 실제 Supabase 검사) |
| 정적 분석 | 오류 0, 경고 0, info 22 | `flutter analyze --no-fatal-infos` |
| Android release APK | 성공 | `flutter build apk --release`, 68,651,066바이트 |
| APK 서명과 버전 | 일치 | apksigner 인증서 SHA-256 `645255838c07f212885c24caa5be1314ef09df700d507dbf4090b30fa5b1923d`, aapt2 versionName 1.5.0 / versionCode 9 |
| Windows release 빌드 | 성공 | `flutter build windows --release`, exe 제품 버전 1.5.0+9 |
| Windows zip 실행 | 성공 | 새 폴더에 풀어 실행, 창 제목 '루티닝' 표시 후 종료 |

## 릴리스 산출물
| 파일 | 크기(바이트) | SHA-256 |
|---|---|---|
| Routining-1.5.0.apk | 68,651,066 | `536dffe5db9d39af080799925201c9a9877691e1f4c503e560264892ac0e7fad` |
| Routining-1.5.0-windows-x64.zip | 13,910,192 | `1820ad92beefa6d308d0a6830795493d32a52aecd813e97b38a4014d8abaf5cb` |

- 패키지 com.sundo.my_routine, minSdk 24, targetSdk 36.
- 태그 `v1.5.0`은 이 보고서를 포함한 릴리스 커밋을 가리킨다. 코드는 2034f8b 이후 버전 번호만 바뀌었다.

### 재현 명령
```powershell
cd C:\Users\kimt9\routining
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release
flutter build windows --release
```

## 한계
- 트레이 클릭, 항상 위, 창 숨김의 수동 확인과 폰↔PC 실시간 동기화 확인은 남아 있다(M6).
- Windows exe는 코드 서명이 없어 SmartScreen 경고가 뜰 수 있다.
- APK는 디버그 키로 서명한다(스토어 배포용 아님).

## 관련 문서
- [버전 기록서](../00_버전_기록서.md), [PM](../../00_PM.md), [인계 04](../../../Agent_handoff/04_윈도우_위젯과_기기_동기화.md), [버전 대응표](../../공통/문서번호_대응표.md).

## Change History
| 시각 | 모델 | 사용자 요구사항 | 작업 | 변경 요약 |
|---|---|---|---|---|
| 2026-12-20 05:15:19 KST | `claude-opus-5-5` | 필요한 조치와 릴리스까지 | v1.5.0 배포 | Windows 환경 구축과 문제 해결, 검증, APK와 Windows zip 배포 |
