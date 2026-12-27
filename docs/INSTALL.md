# 앱을 아이폰에 무료로 설치하기

**평소 쓰는 Apple 계정은 Sideloadly에 절대 입력하지 않는다.** 아이폰에 로그인된 계정도 바꾸지 않는다.

Sideloadly는 Apple 공식 프로그램이 아니다. 여기 적힌 주소에서만 받는다. 이름이 비슷한 다른 사이트가 있다.

## 1. 새 Apple 계정 만들기

[account.apple.com](https://account.apple.com)에서 이 용도로만 쓸 계정을 만든다. 평소 계정과 다른 이메일 주소가 필요하고, 비밀번호도 다르게 정한다.

## 2. 노트북에 설치하기

1. Microsoft Store에서 받은 iTunes가 있으면 제거한다.
2. [Apple의 iTunes](https://www.apple.com/itunes/download/win64)를 설치한다.
3. [Sideloadly](https://sideloadly.io/SideloadlySetup64.exe)를 설치한다.
4. 노트북을 다시 시작한다.

## 3. 앱 파일 받기

[AlbumProbe.ipa](https://github.com/free286328-bit/album-sorter/releases/download/probe-0.2.0/AlbumProbe.ipa)를 받는다. 로그인이나 압축 풀기는 필요 없다.

## 4. 아이폰에 넣기

1. 아이폰을 케이블로 연결하고 아이폰에서 "신뢰"를 누른다.
2. Sideloadly에 `AlbumProbe.ipa`를 끌어다 놓는다.
3. **1번에서 새로 만든 계정**의 이메일을 넣고 Start를 누른다.
4. `Login failed at apptokens (-22411)`이 나오면 새 계정으로 [developer.apple.com/account](https://developer.apple.com/account)에 로그인해 요청하는 확인을 마친 뒤 Start를 다시 누른다. 유료 가입은 하지 않는다. 한 번 이 방법으로 해결됐다.

## 5. 아이폰에서 허용하기

1. 설정 > 일반 > VPN 및 기기 관리에서 새 계정의 이메일을 눌러 신뢰한다.
2. 설정 > 개인정보 보호 및 보안 맨 아래의 개발자 모드를 켜고 재시동한다. 다시 켜진 뒤 나오는 창에서 켜기를 누르고 아이폰 암호를 입력한다. 개발자 모드는 앱을 넣은 뒤에야 보일 수 있다.

개발자 모드는 아이폰의 보호 기능을 일부 낮춘다. 확인이 끝나면 같은 곳에서 끈다. 끄면 이 앱은 열리지 않는다.

## 6. 확인하기

1. "앨범 정리" 앱을 열고 "시작"을 누른 뒤 사진 전체 접근을 허용한다.
2. "테스트 앨범 만들기"를 누른다. 번호 그림 12장이 새로 생긴다. 기존 사진은 쓰지 않는다.
3. 사진 앱에서 "앨범정리 테스트" 앨범의 순서를 본다.
4. "순서 뒤집기"를 누르고 사진 앱과 [iCloud.com](https://www.icloud.com/photos)에서 순서가 뒤집혔는지 본다.
5. "처음 순서로 복원"을 누르고 되돌아왔는지 본다.

## 7. 촬영 시기 알아보기

1. 앨범을 고르고 "촬영 시기 알아보기", "분석 시작"을 누른다. 앨범을 읽기만 한다. Wi-Fi와 충전기를 연결하고 화면을 켜 둔다.
2. "활동 시기 자료 불러오기"로 활동 시기 파일을 고른다.
3. 비슷한 장면의 묶음을 열어 아는 데까지 시기를 고른다.

확인이 끝나면 앱과 Sideloadly를 지우고, 테스트 앨범의 번호 그림을 삭제해도 된다.
