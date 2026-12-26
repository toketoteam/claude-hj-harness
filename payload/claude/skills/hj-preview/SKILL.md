---
name: hj-preview
description: {{PROJECT}} 화면의 정적 HTML 미리보기를 만들어 브라우저로 열기
---
hj-preview 에이전트에 task 폴더와 화면, 상태를 지정해 만들고 메인이 `Start-Process "<절대경로>"`로 브라우저를 연다. 배치가 바뀌는 화면이면 `원본_` 파일도 함께 요청한다. 작업본은 고치지 않는다.
