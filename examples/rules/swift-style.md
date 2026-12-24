# Swift 代码规范（示例规则）

把这个文件放到项目的 `.hawk/rules/` 目录下，Hawk 每轮任务开始时都会常驻注入。

## 语言与命名

- 所有回复、代码注释、提交信息一律使用中文。
- 类型名用 UpperCamelCase，方法 / 变量用 lowerCamelCase，常量用 lowerCamelCase 而非 SCREAMING_CASE。
- 布尔量以 `is` / `has` / `should` 开头，例如 `isRunning`、`hasLoadedRules`。

## 改动纪律

- 修改文件前必须先 `read_file` 读原文，禁止凭猜测直接改写。
- 一次改动只解决一个问题，不要顺手重排无关代码或改动格式。
- 不引入新的第三方依赖，除非我明确要求。

## Swift / SwiftUI

- 状态模型统一用 `@Observable`，不要用旧的 `ObservableObject` + `@Published`。
- 并发优先 `async/await`，避免自己管理 `DispatchQueue`。
- 面向用户的文案不要出现 emoji。
- 新增的公开类型 / 非显然的方法必须有中文文档注释。

## 禁止事项

- 禁止执行 `rm` / `rmdir` / `git reset --hard` 等破坏性命令。
- 不要修改 `.xcodeproj/project.pbxproj` 之外还要重构构建配置，除非任务明确要求。
