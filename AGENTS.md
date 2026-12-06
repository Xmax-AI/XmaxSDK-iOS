# XmaxSDK 项目规范

## README 修改边界

- README 是面向 SDK 使用方的接入指南，帮助用户完成安装、初始化和基本使用，不承担完整介绍 SDK 架构与内部机制的职责。
- 实现功能、修复问题和重构代码，不默认包含 README 修改。不得为了展示本次工作而自行新增章节、扩展需求或补充机制说明。
- 只有用户明确要求修改 README，或现有接入步骤、示例因本次变更失效时，才修改相应内容。发版时只同步必要的安装版本号和下载链接。
- README 不写信令协议、重试时序、ACK 处理、心跳和计费字段、生命周期调度、内部架构、实现过程、调试信息或测试结果等内部细节。
- 新增公开 API 不意味着自动给 README 增加章节。API 的使用契约写在对应源码注释中；额外的用法文档按用户明确要求提供。
- 必要的 README 修改应保持最小范围，不顺带调整其他章节、重组文档或扩写完整功能介绍。
- 检查最终差异时，README 的每一处改动都必须能对应到用户的文档要求、失效的现有接入内容或本次发版所需的版本信息，不能仅以“新增了功能”为理由。

## XmaxSDK Documentation and Formatting Guidelines

### 1. Scope and Principles

This document defines the documentation and formatting conventions for XmaxSDK Swift source files. It does not apply to the example app unless explicitly requested.

Documentation should help developers understand what an API does, when to use it, and which conditions affect its behavior. Internal documentation should make responsibilities and implementation constraints clear to maintainers.

Follow these principles:

- **Accuracy:** Describe the implemented contract, not intended or assumed behavior.
- **Clarity:** Lead with the result or responsibility. Use precise, consistent terminology.
- **Relevance:** Include information that affects correct use or maintenance.
- **Restraint:** Explain each contract in one appropriate place. Avoid boilerplate and repeated descriptions.
- **Consistency:** Apply the same terminology, structure, and spacing throughout the SDK.

Before adding a detail, ask: **Would omitting this information cause a developer to misuse the API?** If not, leave it out unless it explains an essential responsibility or maintenance constraint. Describe the contract, not each step of the implementation.

Documentation and formatting changes must not alter runtime behavior, API signatures, parameter order, or access control unless separately authorized.

### 2. Language and Voice

Write SDK comments in English using familiar Swift documentation conventions. These are project conventions, not a requirement to reproduce Apple's documentation verbatim.

- Use a short summary sentence followed by additional detail only when necessary.
- Describe types as objects or capabilities: “A receiver for video frames from an external source.”
- Describe methods with a direct, third-person verb: “Creates,” “Starts,” “Stops,” “Submits,” or “Updates.”
- Describe properties by their meaning: “The source frame dimensions, frame rate, and encoding options.”
- Boolean descriptions may use “A Boolean value that indicates whether…” when it improves clarity; do not use it mechanically.
- Refer to the integrating application as “your app” and to the SDK as “XmaxSDK.”
- Use established terms such as *frame*, *pixel buffer*, *timestamp*, *bitrate*, and *session*. Do not use different terms for the same concept.

Avoid introductory filler such as “This method is used to…,” promotional language, literal translations, and explanations that merely restate a declaration's type.

Comments describe the current contract. Do not include debugging observations, implementation history, abandoned approaches, or statements such as “matches Android.” Document platform differences only when they affect behavior or API use.

This language policy applies to source comments, not localized log messages, user-facing strings, or the prescribed author name in file headers.

### 3. Documentation Coverage

Document every type, protocol, method, initializer, property, and enum case, including internal and private declarations. Keep the depth proportional to the declaration's responsibility.

- **Types and protocols:** Explain the represented object, capability, or responsibility.
- **Methods:** Explain the result and any conditions required to obtain it.
- **Properties:** Explain the value's meaning, including units or scope when relevant.
- **Enum cases:** Explain the represented state or choice and the meaning of associated values.
- **Private helpers:** Explain their purpose or invariant without narrating individual statements.

Document constraints that cannot be reliably inferred from the signature, including:

- Units, valid ranges, and meaningful defaults.
- Required state and permitted call timing.
- Actor isolation and callback delivery context when relevant to callers.
- Buffer ownership, copying, and reuse rules.
- Timestamp requirements and behavior across seeks or playback loops.
- Cancellation, recoverable failures, and cleanup behavior that affect API use.
- The distinction between capture, encoding, transmission, and rendering metrics.

Do not omit these contracts merely to shorten a comment. Conversely, do not invent guarantees about thread safety, timing, resource ownership, or failure recovery that the implementation does not provide.

### 4. DocC Structure

Use `///` for declaration documentation. Organize a comment in this order:

1. A concise summary.
2. Additional behavior or usage constraints, if needed.
3. Parameter descriptions, in declaration order.
4. Return-value documentation, if needed.
5. Thrown-error documentation, if applicable.

Separate these sections with one empty `///` line. Omit sections that have no useful content.

#### Parameters, Return Values, and Errors

- Use `- Parameter name:` for one parameter or `- Parameters:` for multiple parameters.
- Match parameter names and order to the actual declaration. Document meaning and constraints rather than repeating types.
- Use `- Returns:` to explain a result that the summary does not already make clear. Do not add it to `Void` methods or initializers.
- Use `- Throws:` only for throwing declarations. Describe failure conditions; do not claim that every failure has the same concrete error type unless guaranteed.
- Describe asynchronous failure callbacks in the behavior section, not as thrown errors.

#### Initializers

For an initializer that only assigns documented properties, a brief summary is sufficient. Do not repeat every property description as an initializer parameter description.

Validation, transformations, or resource allocation do not automatically require additional documentation. Describe them only when they affect correct use, observable behavior that callers must account for, or resource ownership.

For example, routine API key whitespace cleanup does not need to appear in a configuration initializer's summary:

```swift
// Avoid:
/// Creates a configuration and trims whitespace and newlines from the API key.

// Prefer:
/// Creates a client configuration.
```

The shorter summary describes the initializer's purpose without narrating an incidental implementation step.

#### Example: Buffer and Timestamp Contracts

```swift
/// Submits a video frame for local preview and realtime generation.
///
/// XmaxSDK copies or resizes the pixels before this method returns. You can
/// reuse the buffer afterward, but must not modify it during submission.
/// Invalid, duplicate, or decreasing timestamps are ignored.
///
/// - Parameters:
///   - pixelBuffer: An upright NV12 video-range (`420v`) or BGRA buffer whose
///     dimensions match the source's `videoFormat`, with any required mirroring
///     already applied.
///   - timestamp: A nonnegative, strictly increasing timestamp from a monotonic
///     clock. Keep timestamps increasing across seeks and playback loops.
func pushVideo(
    _ pixelBuffer: CVPixelBuffer,
    timestamp: CMTime
)
```

The additional detail is appropriate because buffer reuse and timestamp behavior are not expressed by the signature.

### 5. Optional Values and Shared Contracts

Do not explain optionality simply because a declaration contains `?`. Document `nil`, zero, or an empty collection only when it has a meaningful effect on API use.

State a shared convention once in the relevant type or member's documentation. Document individual exceptions separately. Do not infer that a missing value means “unavailable,” “not yet collected,” or “unsupported” without verifying the implementation.

The following example is illustrative; it assumes that `nil` means the corresponding statistic is unavailable:

```swift
/// Statistics for the outgoing video stream.
///
/// Values are `nil` when the corresponding statistics are unavailable.
struct UplinkVideoStatistics {

    /// The encoded width, in pixels.
    let width: Int?

    /// The encoded height, in pixels.
    let height: Int?

    /// Creates uplink video statistics.
    init(
        width: Int?,
        height: Int?
    ) {
        self.width = width
        self.height = height
    }
}
```

Consolidate repeated wording, not distinct behavior. Capture, encoding, and transmission frame rates still require separate definitions, as do metric units and measurement scopes.

### 6. Member Organization

Keep related members together, such as a state value and its listener, or the tasks and bookkeeping for one termination operation. Their proximity does not require a heading.

- Use `///` only to document a specific declaration, never as a standalone section title.
- Omit section headings in short types and small property groups when the member documentation already makes their responsibilities clear.
- In long files, use `// MARK: - ...` sparingly where a section provides a useful navigation destination in Xcode.
- Use short, concrete English titles such as `Dependencies`, `State`, or `Lifecycle`. Avoid abstract labels such as `Failure validity`.
- Do not mechanically replace every old heading with a `MARK`, or add a section for every few properties. A `MARK` does not replace declaration documentation.

For example, a short error handler needs only its property documentation:

```swift
/// The revision used to reject failures from previous media bindings.
private var mediaRevision = UUID()

/// The revision used to reject failures from previous connections.
private var connectionRevision = UUID()
```

When a larger type benefits from navigation, place the section marker before its declarations:

```swift
// MARK: - Dependencies

/// The service that creates and closes realtime sessions.
private let sessionService: any RealtimeSessionServicing
```

Do not introduce new objects, abstractions, or state solely to make documentation groups appear symmetrical.

### 7. Formatting

#### Comments and Whitespace

- Use `///` for declaration documentation only.
- Use `//` for implementation explanations, the standard file header, and `MARK` navigation comments.
- Explain intent or constraints inside a method; do not paraphrase each statement.
- Separate distinct logical steps inside a method with one blank line. Keep a step's statements together.
- Make phase changes visible: validation, resource or task creation, callback binding, execution, state commitment, and notification often form separate groups. Use the method's responsibilities, not a fixed line count, to choose boundaries.
- Keep a declaration with the conditional that initializes it, and keep closely related calculations, validation checks, or assignments together. Do not insert a blank line after every statement or control-flow block.
- Keep a declaration's documentation directly above that declaration.
- Separate adjacent documented members and section markers with exactly one blank line. Do not use consecutive blank lines.
- Leave one blank line between a type's opening brace and its first member's documentation or section marker.

#### Declarations

Place each parameter of a method or initializer declaration on its own line, including declarations with a single parameter. Keep parameterless declarations as `()`.

Align the closing parenthesis with the declaration's indentation. Keep effects, the return type, and the opening brace after the closing parenthesis when they fit naturally.

```swift
/// Reports a source failure that prevents further frame delivery.
///
/// - Parameter error: The unrecoverable capture, decoding, or processing error.
func reportError(
    _ error: any Error
)
```

#### Calls

Expand method and initializer calls with multiple arguments. Place each argument on its own line and the closing parenthesis on a separate line. Simple single-argument calls may remain on one line; expand long or nested calls for readability.

Keep compact calls inside string interpolation on one line. Do not split a string merely to expand an interpolation expression.

Compact scalar calculations, such as `min` and `max`, may remain on one line when expanding them would obscure the expression.

```swift
XmaxLogger.configure(
    options: configuration.loggerOptions,
    language: configuration.environment == .china ? .chinese : .english
)
```

Indent parameter and argument lists by four spaces relative to their enclosing declaration or call. Indent nested calls by their nesting level. Preserve argument order and labels.

#### Conditions and Expressions

Keep short `if` and `guard` conditions on one line, including simple optional bindings. Break long conditions at logical boundaries rather than placing every condition on a separate line automatically. Keep assignment names with the start of their expressions when practical.

Write short messages as complete string literals instead of concatenating fragments solely to wrap a line. Use multiline string literals for structured logs when they improve readability, preserving the message's content and indentation.

### 8. Standard File Header

Use the following header for SDK Swift source files. Replace only the filename; preserve the organization, author, repository URL, and copyright notice.

```text
//
//  RealtimeModel.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//
```

Do not add a license identifier or change legal attribution as part of a formatting-only edit.

### 9. Documentation and Assets

- Store internal development documentation in `Docs/`.
- Keep internal documents excluded from Git through `.gitignore`. Verify their tracking status: ignoring a path does not untrack an existing file.
- Store public README assets and supporting integration documents in `Materials/`, and keep them under version control.
- Update references when moving or renaming documentation or assets.

### 10. Review Checklist

Before completing a documentation or formatting change, verify that:

- Every applicable declaration has a concise English description.
- Summaries describe responsibilities or results rather than implementation history.
- Additional details prevent misuse or explain an essential maintenance constraint; incidental implementation steps are omitted.
- Parameter names and documentation order match the declaration.
- Return-value and error sections contain useful, nonduplicated information.
- Units, ranges, state requirements, ownership, and concurrency contracts match the implementation.
- Shared conventions are documented once; exceptions remain explicit.
- Related members stay together, `///` documents declarations only, and `MARK` sections are used sparingly for navigation.
- There are no redundant section headings or consecutive blank lines.
- Declarations and calls follow the multiline parameter and argument rules.
- File headers, repository links, and document references are consistent.
- Internal documents remain untracked, and public assets remain tracked.
- No behavior, API, access-control, or example-app changes were introduced unintentionally.
