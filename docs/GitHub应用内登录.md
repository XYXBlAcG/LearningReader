# GitHub 应用内登录

知序支持两种「不离开应用」的 GitHub 登录方式。目前代码已全部就绪，缺的是项目方一次性注册应用并填配置。

## 方式一：应用内设备码（无需后端，现在就能用）

这是当前默认路径：用户在知序的 GitHub 设置里填 Client ID → 应用内弹出验证码 → 点「在应用内打开 GitHub 验证页」，在应用内浏览器里确认后回到知序，登录自动完成。全程不复制链接、不离开应用。

要让它对普通用户「零配置」，需要项目方注册一次 GitHub App，把 Client ID 写进配置：

1. 打开 <https://github.com/settings/apps/new> 创建 GitHub App。
2. 勾选 **Device flow**（Enable Device Flow）。
3. 权限：读数课程时 **Contents: Read-only**、**Metadata: Read-only**；需要手动提交课程或个人同步时把 Contents 改为 Read and write。
4. 不需要 Client Secret、私钥或回调地址。
5. 复制 **Client ID**，填入 `Apps/iOS/project.yml` 与 `Apps/Mac/project.yml` 的 `GitHubOAuthClientID`（或开发调试时在 UserDefaults 写 `githubWebClientID`）。
6. 把 Client ID 内置后，普通用户打开设置只需点「使用 GitHub 登录」，不再看到 Client ID 输入框。

注意：Client ID 是公开信息，可以放进仓库；Client Secret 不行。

## 方式二：应用内网页登录（一次点击，需要一个小兑换服务）

目标是「点一下 → 应用内 Safari 里点 Authorize → 自动回到知序」。

GitHub 的 token 端点**强制要求 client_secret**（即使使用 PKCE，OAuth App 与 GitHub App 都一样），所以纯客户端无法完成网页流。需要三样东西：

### 1. OAuth 应用（或 GitHub App）

- 注册 OAuth App：<https://github.com/settings/developers> → New OAuth App。
- **Authorization callback URL** 填 bounce 页地址，例如 `https://xyxblacg.github.io/zhixu-oauth/callback.html`。
- 记下 Client ID 与 Client Secret（Secret 只放服务器）。

### 2. Bounce 页（把授权码转发回应用）

GitHub 只接受 https 回调，无法直接回调 `zhixu://`。仓库里的 [Tools/github-oauth-callback.html](../Tools/github-oauth-callback.html) 就是转发页：它把 `?code&state` 原样拼到 `zhixu://github-oauth` 上并立即跳转。

把它托管到任意 HTTPS 静态站点（GitHub Pages 即可），地址与第 1 步的回调地址一致。

### 3. 兑换服务（持有 Client Secret）

一个极小的 HTTPS 接口，例如 `POST https://api.example.com/github/token`：

- 请求体（应用发送）：`client_id`、`code`、`redirect_uri`、`code_verifier`
- 服务端补上 `client_secret` 后转发到 `https://github.com/login/oauth/access_token`，把 GitHub 的 JSON 原样返回。
- 只做兑换，不记录 code 与 token；限制来源与频率。

Cloudflare Worker 示例：

```js
export default {
  async fetch(request, env) {
    if (request.method !== "POST") return new Response("method", { status: 405 });
    const body = await request.json();
    const response = await fetch("https://github.com/login/oauth/access_token", {
      method: "POST",
      headers: { Accept: "application/json", "Content-Type": "application/json" },
      body: JSON.stringify({
        client_id: body.client_id,
        client_secret: env.GITHUB_CLIENT_SECRET,
        code: body.code,
        redirect_uri: body.redirect_uri,
        code_verifier: body.code_verifier,
      }),
    });
    return new Response(await response.text(), {
      status: response.status,
      headers: { "Content-Type": "application/json" },
    });
  },
};
```

### 4. 配置

| 配置项 | Info.plist 键 | 开发用 UserDefaults 覆盖 |
| --- | --- | --- |
| Client ID | `GitHubOAuthClientID` | `githubWebClientID` |
| 回调地址（bounce 页） | `GitHubOAuthRedirect` | `githubWebRedirect` |
| 兑换服务地址 | `GitHubOAuthExchangeURL` | `githubWebExchangeURL` |

三项齐备后，设置页自动显示「使用 GitHub 登录」一键入口，不再展示 Client ID 输入框。应用内用 `ASWebAuthenticationSession` 打开 GitHub 授权页，共享 Safari 已有登录态；回调经 bounce 页转成 `zhixu://github-oauth`，应用捕获后完成 PKCE 校验并兑换 token。

**开发期临时方案**：没有兑换服务时，可在 UserDefaults 写 `githubWebClientSecret` 直接兑换。仅限本机调试，绝不随应用分发。

## 安全约定

- Client Secret 只存在服务器；仓库和客户端包内不得出现。
- PKCE（S256）与 `state` 校验始终启用，授权码一次性使用。
- token 存 Keychain，退出登录只清凭据、保留离线课程。
- 兑换服务部署后建议加 App Attest 或至少来源限流，防止被当作公开代理。

## 验证

- 单元测试：`swift test --filter GitHubOAuthTests`（9 项，覆盖 PKCE 向量、授权 URL、state 校验、直连 secret 与服务端兑换两条路径、错误透传）。
- 真机验收：登录一次 → 杀掉应用重开仍在线；连续使用超过 access token 有效期仍能同步；撤销授权后有清晰提示且不丢本地数据。
