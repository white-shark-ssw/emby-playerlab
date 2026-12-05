# 完成通知规则（Bark / ChatGPT-Notify）

可选机制，只有具备 `white-shark-ssw/ChatGPT-Notify` PR #1 顶层评论写权限的会话才执行。没有该权限的工具直接跳过，不影响项目工作，也不得声称已发送。

## 何时发送

只在交付节点发送，每个用户轮次最多发一次：

- IPA 已出、可以交给用户测试；
- 需要用户做决定、操作或真机测试；
- 任务完成或合并。

普通问答、中间进度一律不发。用户在当前轮说“不用通知”时，以用户为准。

## 怎么发

1. 先完成本轮的全部工作，并写好最终回答。
2. 在 `white-shark-ssw/ChatGPT-Notify` PR #1 添加一条**顶层** Conversation 评论，内容为：

   ```text
   [BARK_NOTIFY_V1]
   {"project":"OnePlayer","title":"<6–22 字的任务标题>","body":"<最终回答开头，最多 500 字符>","url":"https://chatgpt.com/"}
   ```

   - 第一行必须精确为 `[BARK_NOTIFY_V1]`，第二行起是合法 JSON。
   - 不需要传 `group`；通知中心会固定使用 `ChatGPT-Notify`。
3. 用返回的 comment id，立即把同一条评论改成 `<!-- ChatGPT-Notify transient payload redacted -->`。通知中心的 workflow 只监听 created 事件，所以立即擦除不影响推送，Action 结束后还会删除这条评论。
4. 再输出最终回答。

不要创建 inline review comment 或 PR review，也不要把通知写进 OnePlayer 自己的 issue/PR。

## 失败处理

- 没有写权限：在回答末尾注明 `Bark 通知未发送：当前会话没有 GitHub PR 评论写权限。`
- 评论已创建但擦除失败：注明 `Bark 通知已触发，但临时评论擦除失败，请检查通知 PR #1。`

## 隐私

评论正文在“创建 → 擦除”之间会短暂公开，所以通知里不得包含密码、Token、Cookie、Bark Key、私有下载直链或媒体地址。Bark Key 只存放在通知中心仓库的 Actions Secret 里。

通知只说明“这一轮有结果了”，不代表任何证据等级。标题和正文要沿用真实的证据等级，不得把 IPA 已出说成真机通过。
