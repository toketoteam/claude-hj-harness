---
name: hj-apply
description: 승인된 {{PROJECT}} candidate 또는 따라치기 내용을 작업본에 반영
disable-model-invocation: true
---
대상 task 폴더와 승인 범위를 확인한다. candidate가 있으면 반영 직전에 Check를 실행하고, 실패하면 중단하고 묻는다. 훅에 막히면 Shift+Tab 전환(accept edits)을 요청한다.
파일을 통째로 바꾸지 말고 승인한 변경만 Edit로 적용한다. HJ-REVIEW 줄은 옮기지 않는다. candidate로 작업했으면 적용 후 Compare를 실행하고, 여러 파일이면 hj-post로 검토한다. 승인하지 않은 차이, 인코딩·줄바꿈 경고가 있으면 보고한다.
공통 절차는 `{{CLAUDE}}\skills\hj-develop\SKILL.md`를 따르되 이 요청에 해당하는 단계만 수행한다.
