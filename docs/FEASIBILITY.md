# 실현 가능성 검토

작성일: 2026-12-27

## 결론

기존 앨범의 순서를 바꾸는 공식 기능이 있다. 다만 아이폰에서 실행되는 앱만 쓸 수 있고, Windows나 웹에서 쓸 수 있는 공식 방법은 찾지 못했다. 그래서 아이폰 앱으로 만들고, 빌드는 원격 Mac에 맡기는 경로를 추천한다.

가상 아이폰에서는 순서 읽기, 변경, 복원이 모두 됐다. PhotoKit이 가끔 항목을 다른 자리에 두는 문제가 있어, 다시 읽고 바로잡는 절차를 넣었다. 실제 아이폰의 테스트 앨범에서도 사진 앱에 바뀐 순서가 보이고 복원됐다.

## 구분해서 본 것

| 질문 | 답 |
|---|---|
| 앨범의 구성과 순서를 읽을 수 있는가 | 앨범 안의 자료는 공식 기능으로 읽는다. 읽은 순서가 사용자 지정 순서인지는 문서에 없지만 가상 아이폰에서 확인했다. |
| 사진 앱의 실제 앨범 순서를 바꿀 수 있는가 | `moveAssets(at:to:)`가 앨범 안의 항목을 옮긴다고 문서에 적혀 있다. 앱 내부 정렬과 달리 사진 보관함 자체에 변경을 요청한다. |
| 촬영 날짜를 고쳐야 하는가 | 아니다. 순서 변경은 앨범에 대한 요청이고 사진의 날짜는 별개다. |
| 앨범마다 허용 여부가 다른가 | 그렇다. `canPerform(.rearrangeContent)`로 먼저 확인한다. |
| 도중에 앨범이 바뀌면 | 읽어 둔 목록을 함께 넘기면 PhotoKit이 위치를 맞춰 준다. 이 프로젝트는 그 전에 목록이 다르면 적용을 멈춘다. |

## 문서로 알 수 없는 것

1. 정렬 조건 없이 읽으면 사용자 지정 순서가 나오는가 → 가상 아이폰에서 확인함
2. 이동 수백 번을 한 번에 요청해도 정확한가 → 가끔 어긋남. 다시 읽고 바로잡아 해결함
3. 사진 앱 화면에 같은 순서로 보이는가 → 실제 아이폰에서 확인함
4. 바뀐 순서가 iCloud로 동기화되는가 → iCloud.com에서 보였다고 사용자가 답함

## 경로 비교

| 경로 | 앨범 순서 변경 | 판단 |
|---|---|---|
| iCloud.com | 도움말에 있는 앨범 기능은 만들기, 추가, 이름 변경, 제거, 삭제다. 순서 변경은 없다. | 제외 |
| iCloud for Windows | 확인한 도움말에 순서 변경 언급이 없다. 세부 도움말 전체를 읽지는 못했다. | 제외 |
| Windows에서 바로 만든 프로그램 | PhotoKit은 Apple 기기에서만 동작한다. | 제외 |
| 아이폰 앱 (PhotoKit) | 공식 지원 | **선택** |
| Pythonista 앱에서 스크립트 실행 | 내장 사진 기능 문서에 순서 변경이 없어 우회 호출이 필요하다. 9.99달러이고, 확인한 App Store 화면 기준 마지막 업데이트가 2023년 4월이다. | 오래 쓰기에 불안해 제외 |

## Mac 없이 설치하고 오래 쓰는 방법

비용이 들지 않는 방법을 우선한다. 앨범 순서는 사진 앱에 저장되므로 앱이 만료되어도 그대로 남는다. 앱은 자료를 정리할 때만 열리면 된다.

| 방법 | 비용 | 유지 부담 | 판단 |
|---|---|---|---|
| Sideloadly로 필요할 때 다시 설치 | 무료 | 7일이 지나면 앱이 열리지 않는다. 새 자료를 정리할 때 케이블로 다시 설치한다. | **우선 사용** |
| Sideloadly 자동 갱신 | 무료 | 만료 전에 노트북과 아이폰이 같은 Wi-Fi에 있고 노트북이 켜져 있어야 한다. | 자주 쓰면 고려 |
| SideStore | 무료 | 아이폰에서 갱신하지만 처음 설정이 길고 VPN 앱이 필요하다. | 설정 부담이 큼 |
| 무료 Apple 계정 + Mac의 Xcode | 무료 | 공식 방법이지만 Mac이 필요하고 7일마다 만료된다. | Mac을 빌릴 수 있을 때 |
| Apple Developer Program + TestFlight | 연 99달러 | 빌드가 90일 뒤 만료되지만 자동으로 새로 올릴 수 있다. | 무료 방법이 불편할 때 |

Apple의 연회비 면제는 비영리 단체, 교육기관, 정부 기관만 신청할 수 있고 개인은 대상이 아니다.

Sideloadly와 SideStore는 Apple 공식 프로그램이 아니며 Apple 계정 비밀번호를 입력해야 한다. Sideloadly는 비밀번호를 Apple에만 보낸다고 밝히지만 이 프로젝트에서 검증하지는 않았다. 그래서 **평소 쓰는 계정이 아닌 새 Apple 계정만 쓴다.** Apple이 방식을 바꾸면 갑자기 쓸 수 없게 될 수도 있다. 다시 설치한 뒤 앱 안의 기록이 남는지는 아이폰에서 확인해야 한다.

원격 Mac은 GitHub Actions를 쓴다. 비공개 저장소는 무료 요금제에 매달 12달러어치가 포함되고 Mac은 분당 0.062달러이므로 한 달에 약 190분이다. 결제 수단이 등록되어 있지 않으면 초과 시 요금이 나가지 않고 멈춘다. 공개 저장소는 무료다.

## 진행 순서

1. GitHub의 Mac에 있는 아이폰 시뮬레이터에서 1, 2번을 확인한다. 추가 비용이 없다. (완료)
2. 새 Apple 계정으로 점검 앱을 아이폰에 무료로 설치한다.
3. 테스트 앨범에서 3, 4번을 확인한다. iCloud.com에 앨범의 사용자 지정 순서가 보이는 것을 확인했으므로 동기화 결과는 거기서 본다.
4. 모두 통과한 뒤 본 앱 개발로 넘어간다.

## 출처

- [PHAssetCollectionChangeRequest](https://developer.apple.com/documentation/photos/phassetcollectionchangerequest)
- [moveAssets(at:to:)](https://developer.apple.com/documentation/photos/phassetcollectionchangerequest/moveassets(at:to:))
- [init(for:assets:)](https://developer.apple.com/documentation/photos/phassetcollectionchangerequest/init(for:assets:))
- [iCloud.com에서 앨범 정리](https://support.apple.com/guide/icloud/organize-photos-and-videos-mm6feb05b125/icloud)
- [Apple 개발자 등록 유형 비교](https://developer.apple.com/support/compare-memberships)
- [Apple Developer Program 연회비](https://developer.apple.com/kr/programs/)
- [TestFlight 개요](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)
- [Sideloadly](https://sideloadly.io/index.html)
- [Sideloadly FAQ](https://sideloadly.io/faq.html)
- [SideStore 설치 과정](https://gigazine.net/gsc_news/en/20260628-sidestore-sideloading-ios/)
- [연회비 면제 대상](https://developer.apple.com/kr/help/account/membership/fee-waivers/)
- [Pythonista 사진 기능 문서](https://omz-software.com/pythonista/docs-3.4/py3/ios/photos.html), [App Store](https://apps.apple.com/us/app/pythonista-3/id1085978097)
- [GitHub Actions 요금](https://docs.github.com/en/billing/managing-billing-for-github-actions/about-billing-for-github-actions), [실행 환경](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)
