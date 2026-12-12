# sauna-automation
Sauna Studio automation


## Scope

Google Chat Bot、Google Workspace API連携、AIエージェント向けsauna-mcp。

## Architecture

Google Cloud SwiftクライアントとWorkspace APIの対応範囲を区別する。Sauna APIが業務データの正本。zunda-pixel/GoogleChatAppおよびそのProjectは独立しており変更しない。

## Verification

実装言語は対応IssueとADRで確定する。実装後はBot署名・権限・冪等性・Workspace scope・MCP認可のテストを行う。Domain-wide delegationは無断で有効化しない。

Workspace社員確認のローカル検証は Swift 6 / macOS 15以上で `swift build` と `swift test` を実行します。Swift CIはこのライブラリをビルドし、合成データのテストを実行します。Google APIへの接続は別途検証します。

## Workspace社員確認

[ADR-0025](https://github.com/sauna-studio/sauna-docs/blob/main/docs/adr/0025-workspace-authorization.md) に沿い、検証器には紐付け済みの不変なDirectoryユーザーIDと、信頼できる設定から指定した顧客ID・グループIDを渡します。呼び出し元が有効化や施設ロールを決定する際は、別途Sauna APIの認可を適用します。照会は順次実行されるため結果はその確認時点の判断に使い、恒久的な認可として保持しません。`.unavailable` では新規有効化や権限の延長を行わず、確定した非所属と一時障害は区別します。

合成アダプターで停止・アーカイブ・ゲスト・削除・組織外・グループ離脱、照会失敗、有限回再試行を検証します。Directory RESTアダプターは [users.get](https://developers.google.com/workspace/admin/directory/reference/rest/v1/users/get) と [members.hasMember](https://developers.google.com/workspace/admin/directory/reference/rest/v1/members/hasMember) を読み取り専用で呼び出し、判定に必要な項目だけを取得します。OAuthトークンの発行や更新は呼び出し側の責務です。テナント・グループへの実アクセスはWorkspace契約後に検証します。アカウントの紐付けと社員ロールの有効化・失効は後続作業です。

現行の Swift クライアントは Admin SDK Directory API v1 の2操作だけを実装しています。要求する OAuth スコープの URI と操作の対応、宛先、取得項目を合成テストで検査します。トークンに実際に付与された権限や管理者の役割はこの試験では確認できません。Google Cloud Swift SDK の調査版、Workspace の候補と実装済みの範囲は [ADR 0034](https://github.com/sauna-studio/sauna-docs/blob/main/docs/adr/0034-google-client-coverage.md) を参照してください。

定期再確認の処理は、Directoryが非適格と確定した場合にだけ失効を要求します。適格または照会不能という結果で権限を付与・延長しません。Sauna側の呼び出し元は、開始時に再利用しないリビジョンを予約し、失効と監査を同じトランザクションで行う必要があります。更新後にエラーが返った場合は、永続状態を再確認します。Sauna APIの永続化・定期実行は後続です。

`swift test --filter DirectoryRecheckTests` では、模擬HTTP応答をDirectory RESTアダプターに渡し、社員資格の再確認から合成ストアでの失効と監査までを検証します。権限不足、所属が不明な応答、再試行上限に達した障害では書き込みを行いません。所属グループの離脱やユーザーの不在が確定した場合は、同じリビジョンを再処理しても失効と監査は1回です。実テナントや実DBには接続しません。

[AGENTS.md](AGENTS.md) と [CONTRIBUTING.md](CONTRIBUTING.md) に従い、Issueの依存関係を満たしてから独立Review Agentを並行起動して実装します。共通規則適用元: [sauna-studio/.github@075c6695309d](https://github.com/sauna-studio/.github/tree/075c6695309d28baad2dc1391d7d3821b81142cc)。
