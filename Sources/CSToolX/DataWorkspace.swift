import AppKit
import ToolCore

@MainActor
final class DataWorkspace: NSView, NSTextFieldDelegate, NSTextViewDelegate {
  let profile: ConnectionProfile
  let sessionID: String
  private let engine: EngineClient
  private var pendingPreview: [JSONValue]?
  private var ddlTarget: String?
  private var ddlTask: Task<Void, Never>?
  private var ddlGeneration = 0
  private var ddlRequestID: UUID?
  private var ddlLoadingTarget: String?
  private var ddlLoadingEpoch: Int?
  private var ddlPending: (target: String, force: Bool, background: Bool)?
  private var ddlDebounce: Task<Void, Never>?
  private var ddlMode = false
  private let ddlScroll = NSTextView.scrollableTextView()
  private var ddlText: NSTextView { ddlScroll.documentView as! NSTextView }
  private let ddlState = Theme.label("", size: 11, muted: true)
  private var ddlRefresh: NSButton!
  private var ddlCopy: NSButton!
  private var ddlCache = DDLCache()
  private var ddlButton: NSButton!
  private let editor: NSTextView
  private let editorScroll: NSScrollView
  private let resultFilter = Theme.field("筛选结果…")
  private let context = Theme.label("", size: 11, muted: true)
  private var projection: ResultProjection?
  private var shownIndices: [Int] = []
  private var browseButton: PaperButton!
  private var queryButton: PaperButton!
  private(set) var queryMode = true
  private var suggestedQuery: String
  private let targetField = Theme.field("ES 索引名称，例如 orders-*")
  private let status = Theme.label("", size: 11, muted: true)
  private let note = Theme.label("", size: 10, muted: true)
  private let errorLabel = Theme.label("", size: 11)
  private let results = TextTable()
  private var output: QueryOutput?
  private var runButton: NSButton!
  private var nextButton: NSButton!
  private var disconnectButton: NSButton!
  private var historyButton: NSButton!
  private var history: [String] = []
  private var historyMenu: PaperMenu?
  private(set) var busy = false
  var onInteraction: (() -> Void)?
  func textDidChange(_ notification: Notification) { onInteraction?() }
  var onDisconnect: (() -> Void)?

  init(profile: ConnectionProfile, sessionID: String, elapsed: Int, engine: EngineClient) {
    self.profile = profile
    self.sessionID = sessionID
    self.engine = engine
    let scroll = NSTextView.scrollableTextView()
    editorScroll = scroll
    suggestedQuery = profile.kind.initialQuery
    editor = scroll.documentView as! NSTextView
    super.init(frame: .zero)
    editor.textColor = Theme.ink
    editor.insertionPointColor = Theme.sage
    editor.selectedTextAttributes = [.backgroundColor: Theme.pale, .foregroundColor: Theme.ink]
    editor.isRichText = false
    editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    editor.textContainerInset = NSSize(width: 13, height: 12)
    editor.backgroundColor = Theme.paper
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isContinuousSpellCheckingEnabled = false
    editor.delegate = self
    editor.string = profile.kind.initialQuery
    editor.setAccessibilityLabel(profile.kind == .redis ? "Redis key 模式" : "查询编辑器")
    disconnectButton = Theme.button("断开", target: self, action: #selector(disconnect))
    toolTip = profile.displayName + " · " + profile.address + " · " + profile.environment
    historyButton = PaperIconButton(symbol: "clock", label: "本次查询历史", target: self, action: #selector(showHistory))
    runButton = Theme.button("执行", target: self, action: #selector(run), primary: true)
    runButton.keyEquivalent = "\r"
    runButton.keyEquivalentModifierMask = [.command]
    browseButton = Theme.button("数据", target: self, action: #selector(selectBrowse)) as? PaperButton
    queryButton = Theme.button("查询", target: self, action: #selector(selectQuery)) as? PaperButton
    context.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    context.stringValue = profile.kind == .es ? "选择索引" : profile.database
    let environment = Theme.label(profile.environment, size: 10, muted: true)
    environment.isHidden = profile.environment.isEmpty
    let toolbar = Theme.stack(
      [browseButton, queryButton, context, NSView(), environment, historyButton, runButton],
      vertical: false, spacing: 8)
    toolbar.detachesHiddenViews = true
    targetField.isHidden = profile.kind != .es
    nextButton = Theme.button("下一批 →", target: self, action: #selector(nextBatch))
    nextButton.isHidden = true
    runButton.toolTip = "执行 ⌘↵"
    note.isHidden = true
    results.scroll.toolTip = "双击单元格查看完整内容"
    resultFilter.delegate = self
    resultFilter.setAccessibilityLabel("筛选当前结果")
    ddlButton = Theme.button("DDL", target: self, action: #selector(showDDL))
    ddlButton.setAccessibilityLabel("查看当前表 DDL")
    ddlButton.toolTip = "查看已预读的表结构；已有内容立即展示，过期后后台更新"
    ddlButton.isHidden = true
    ddlRefresh = PaperIconButton(symbol: "arrow.clockwise", label: "刷新当前表结构", target: self, action: #selector(refreshDDL))
    ddlCopy = PaperIconButton(symbol: "doc.on.doc", label: "复制当前表结构", target: self, action: #selector(copyDDL))
    ddlText.isEditable = false
    ddlText.isRichText = false
    ddlText.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    ddlText.textColor = Theme.ink
    ddlText.backgroundColor = Theme.paper
    ddlText.textContainerInset = NSSize(width: 12, height: 12)
    ddlText.setAccessibilityLabel("DDL 内容")
    ddlScroll.documentView = ddlText
    ddlScroll.hasVerticalScroller = true
    ddlScroll.autohidesScrollers = true
    ddlScroll.drawsBackground = false
    ddlScroll.isHidden = true
    ddlState.setAccessibilityLabel("DDL 状态")
    ddlState.lineBreakMode = .byTruncatingTail
    ddlState.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let resultBar = Theme.stack([resultFilter, status, ddlButton, ddlRefresh, ddlCopy, ddlState, NSView(), nextButton], vertical: false)
    resultBar.detachesHiddenViews = true
    resultFilter.widthAnchor.constraint(equalToConstant: 220).isActive = true
    errorLabel.textColor = NSColor(srgbRed: 0.65, green: 0.39, blue: 0.30, alpha: 1)
    errorLabel.maximumNumberOfLines = 2
    errorLabel.isHidden = true
    let root = Theme.stack(
      [
        toolbar, targetField, scroll, errorLabel, resultBar,
        results.scroll, ddlScroll, note,
      ], spacing: 12)
    root.alignment = .leading
    root.detachesHiddenViews = true
    Theme.pin(root, to: self, inset: 16)
    for view in [
      toolbar, targetField, scroll, errorLabel, resultBar, results.scroll, ddlScroll, note,
    ] {
      view.translatesAutoresizingMaskIntoConstraints = false
      view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }
    scroll.heightAnchor.constraint(equalToConstant: profile.kind == .redis ? 100 : 170).isActive =
      true
    results.scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
    ddlScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
    results.onActivate = { [weak self] row, col in self?.activate(row: row, column: col) }
    setQueryMode(true)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
  @objc private func run() {
    let ns = editor.string as NSString
    let range = editor.selectedRange()
    let sql = profile.kind == .mysql || profile.kind == .pg
    let text =
      sql && range.length > 0 && NSMaxRange(range) <= ns.length
      ? ns.substring(with: range) : editor.string
    perform(action: "query", text: text)
  }
  @objc private func nextBatch() {
    guard let cursor = output?.nextCursor, cursor != "0" else { return }
    perform(action: "query", text: editor.string, cursor: cursor)
  }
  func preview(_ row: [JSONValue]) {
    guard !busy else {
      pendingPreview = row
      return
    }
    let target: String
    if profile.kind == .mysql || profile.kind == .pg {
      guard row.count >= 2, let encoded = try? JSONEncoder().encode([row[0].text, row[1].text]),
        let text = String(data: encoded, encoding: .utf8)
      else { return }
      target = text
    } else {
      guard let first = row.first else { return }
      target = first.text
    }
    cancelDDL()
    ddlTarget = profile.kind == .mysql || profile.kind == .pg ? target : nil
    setQueryMode(false)
    if profile.kind == .mysql || profile.kind == .pg {
      if let query = DataObjectQuery.select(
        kind: profile.kind, schema: row[0].text, table: row[1].text)
      {
        if editor.string == suggestedQuery { editor.string = query }
        suggestedQuery = query
      }
      context.stringValue = row[0].text + "." + row[1].text
    } else {
      context.stringValue = row.first?.text ?? profile.database
    }
    context.toolTip = context.stringValue
    if profile.kind == .es { targetField.stringValue = target }
    perform(action: "preview", text: editor.string, target: target)
    prefetchDDL(row)
  }
  private func setBusy(_ value: Bool) {
    busy = value
    for button in [
      runButton, nextButton, disconnectButton, historyButton, browseButton,
      queryButton,
    ] {
      button?.isEnabled = !value
    }
    status.stringValue = value ? "等待响应…" : ""
    ddlButton?.isEnabled = ddlTarget != nil
    if !value { drainDDL() }
  }
  private func perform(action: String, text: String, target: String? = nil, cursor: String = "0") {
    guard !busy else { return }
    errorLabel.isHidden = true
    setBusy(true)
    let target = target ?? targetField.stringValue
    Task { [weak self] in
      guard let self else { return }
      defer {
        if let row = pendingPreview {
          pendingPreview = nil
          preview(row)
        }
      }
      do {
        let response = try await engine.run(
          id: sessionID, action: action, text: text, target: target, cursor: cursor)
        let rendered = await Task.detached { ResultProjection(response) }.value
        setBusy(false)
        if action == "catalog" {
          status.stringValue = "目录 \(response.rows.count) 项 · \(response.elapsedMs) ms"
        } else {
          output = response
          results.setColumns(response.columns)
          projection = rendered
          applyResultFilter()
          note.stringValue = response.truncated ? "结果已截断，请缩小查询范围" : ""
          note.toolTip = response.note
          note.isHidden = note.stringValue.isEmpty
          nextButton.isHidden =
            profile.kind != .redis || response.nextCursor == nil || response.nextCursor == "0"
          if action == "query" {
            history.removeAll { $0 == text }
            history.insert(text, at: 0)
            history = Array(history.prefix(30))
          }
        }
      } catch {
        setBusy(false)
        errorLabel.stringValue = error.localizedDescription
        errorLabel.isHidden = false
      }
    }
  }
  private func activate(row: Int, column: Int) {
    guard let output, shownIndices.indices.contains(row) else { return }
    let row = shownIndices[row]
    guard output.rows.indices.contains(row) else { return }
    if profile.kind == .redis && output.columns.count == 1 {
      preview(output.rows[row])
      return
    }
    guard column < output.rows[row].count else { return }
    let raw = output.rows[row][column]
    Task { [weak self] in
      guard let self else { return }
      let text = await Task.detached {
        var text = raw.text
        if case .object = raw {
          let encoder = JSONEncoder()
          encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
          text = (try? String(data: encoder.encode(raw), encoding: .utf8)) ?? text
        }
        return text
      }.value
      guard let window = self.window, window.attachedSheet == nil else { return }
      PaperDialog.show(title: output.columns[column], text: text, window: window, detail: true)
    }
  }
  func showQuery() { setQueryMode(true) }
  private func setQueryMode(_ query: Bool) {
    ddlMode = false
    queryMode = query
    updateDDLVisibility()
  }
  private func updateDDLVisibility() {
    browseButton?.selected = !queryMode && !ddlMode
    queryButton?.selected = queryMode
    (ddlButton as? PaperButton)?.selected = ddlMode
    editorScroll.isHidden = !queryMode
    targetField.isHidden = !queryMode || profile.kind != .es
    runButton?.isHidden = !queryMode
    historyButton?.isHidden = !queryMode
    ddlButton?.isHidden = queryMode || ddlTarget == nil
    ddlRefresh?.isHidden = !ddlMode
    ddlCopy?.isHidden = !ddlMode
    ddlState.isHidden = !ddlMode
    ddlScroll.isHidden = !ddlMode
    results.scroll.isHidden = ddlMode
    resultFilter.isHidden = ddlMode
    status.isHidden = ddlMode
    note.isHidden = ddlMode || note.stringValue.isEmpty
    if ddlMode { renderDDL() }
  }
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil { pauseDDL() }
    super.viewWillMove(toWindow: newWindow)
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil, ddlMode { renderDDL(); requestDDL(target: ddlTarget, force: false) }
  }
  // Cancel queued work and old presentation, but keep the single in-flight
  // read until response/engine deadline; Task cancellation is not DB cancellation.
  func pauseDDL() {
    ddlDebounce?.cancel(); ddlDebounce = nil
    ddlPending = nil
    ddlGeneration += 1
  }
  private func cancelDDL() {
    pauseDDL()
    ddlMode = false
    ddlText.string = ""
    ddlState.stringValue = ""
  }
  func invalidateDDLCache() {
    ddlCache.removeAll()
    // Replies from before explicit invalidation must not repopulate the cache.
    ddlCacheEpoch += 1
    pauseDDL()
    if ddlMode { requestDDL(target: ddlTarget, force: true) }
  }
  private var ddlCacheEpoch = 0
  private var ddlFailure: (target: String, message: String)?
  func cancelScheduledDDL() {
    ddlDebounce?.cancel(); ddlDebounce = nil
    if ddlPending?.background == true { ddlPending = nil }
  }
  /// Selection never connects, opens data, or scans siblings. Latest selection only.
  func prefetchDDL(_ row: [JSONValue]) {
    cancelScheduledDDL()
    guard profile.kind == .pg || profile.kind == .mysql, row.count >= 2,
      let data = try? JSONEncoder().encode([row[0].text, row[1].text]),
      let target = String(data: data, encoding: .utf8) else { return }
    if ddlCache.snapshot(for: target)?.isFresh == true { return }
    let generation = ddlGeneration
    ddlDebounce = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
      guard let self, !Task.isCancelled, generation == ddlGeneration else { return }
      ddlDebounce = nil
      requestDDL(target: target, force: false, background: true)
    }
  }
  @objc private func showDDL() {
    guard ddlTarget != nil else { return }
    onInteraction?()
    queryMode = false
    ddlMode = true
    cancelScheduledDDL()
    updateDDLVisibility()
    requestDDL(target: ddlTarget, force: false)
  }
  @objc func refreshDDL() {
    guard ddlMode else { return }
    onInteraction?()
    cancelScheduledDDL()
    requestDDL(target: ddlTarget, force: true)
  }
  @objc private func copyDDL() {
    guard !ddlText.string.isEmpty else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(ddlText.string, forType: .string)
  }
  private func renderDDL() {
    guard ddlMode, window != nil, let target = ddlTarget else { return }
    let snapshot = ddlCache.snapshot(for: target)
    let text = snapshot?.text ?? ""
    if ddlText.string != text { ddlText.string = text }
    let loading = ddlLoadingTarget == target || ddlPending?.target == target
    if loading { ddlState.stringValue = text.isEmpty ? "读取中…" : "更新中…" }
    else if let failure = ddlFailure, failure.target == target {
      ddlState.stringValue = (text.isEmpty ? "读取失败：" : "缓存 · 更新失败：") + failure.message
    } else if let snapshot { ddlState.stringValue = snapshot.isFresh ? "" : "缓存 · 待更新" }
    else { ddlState.stringValue = "" }
    ddlState.toolTip = ddlState.stringValue
    ddlRefresh.isEnabled = !loading
    ddlCopy.isEnabled = !text.isEmpty
  }
  private func requestDDL(target: String?, force: Bool, background: Bool = false) {
    guard let target else { return }
    if !force, ddlCache.snapshot(for: target)?.isFresh == true { renderDDL(); return }
    if ddlLoadingTarget == target, ddlLoadingEpoch == ddlCacheEpoch { renderDDL(); return }
    if background, ddlPending?.background == false { return }
    ddlPending = (target, force, background)
    drainDDL()
    renderDDL()
  }
  private func drainDDL() {
    guard !busy, pendingPreview == nil, ddlRequestID == nil, let wanted = ddlPending else { return }
    ddlPending = nil
    if !wanted.force, ddlCache.snapshot(for: wanted.target)?.isFresh == true { renderDDL(); return }
    let requestID = UUID(), epoch = ddlCacheEpoch
    ddlRequestID = requestID
    ddlLoadingTarget = wanted.target
    ddlLoadingEpoch = epoch
    ddlFailure = nil
    renderDDL()
    let engine = engine, sessionID = sessionID
    // Network/decoding stay outside the UI executor; one request per workspace.
    ddlTask = Task.detached(priority: .utility) { [weak self] in
      let result: Result<String, Error>
      do {
        let response = try await engine.run(id: sessionID, action: "ddl", text: "", target: wanted.target)
        guard !response.truncated, let text = response.rows.first?.first?.text else {
          throw CocoaError(.fileReadCorruptFile)
        }
        result = .success("-- " + response.note + "\n\n" + text)
      } catch { result = .failure(error) }
      await self?.finishDDL(result, target: wanted.target, requestID: requestID, epoch: epoch)
    }
  }
  private func finishDDL(_ result: Result<String, Error>, target: String, requestID: UUID, epoch: Int) {
    guard ddlRequestID == requestID else { return }
    ddlRequestID = nil; ddlLoadingTarget = nil; ddlLoadingEpoch = nil; ddlTask = nil
    if epoch == ddlCacheEpoch {
      switch result {
      case .success(let text): ddlCache.insert(text, for: target)
      case .failure(let error): ddlFailure = (target, error.localizedDescription)
      }
    }
    renderDDL()
    drainDDL()
  }
  @objc private func selectBrowse() {
    onInteraction?()
    setQueryMode(false)
  }
  @objc private func selectQuery() {
    onInteraction?()
    setQueryMode(true)
  }
  func controlTextDidChange(_ obj: Notification) { applyResultFilter() }
  private func applyResultFilter() {
    guard let projection else { return }
    shownIndices = projection.indices(matching: resultFilter.stringValue)
    results.update(shownIndices.map { projection.rows[$0] })
    if !busy, let output {
      let amount =
        shownIndices.count == projection.rows.count
        ? "\(shownIndices.count) 行" : "\(shownIndices.count) / \(projection.rows.count) 行"
      status.stringValue = amount + " · \(output.elapsedMs) ms" + (output.truncated ? " · 已截断" : "")
    }
  }
  @objc private func showHistory() {
    historyMenu?.dismiss()
    let titles =
      history.isEmpty
      ? ["本次会话暂无历史"]
      : history.map {
        String($0.replacingOccurrences(of: "\n", with: " ").prefix(90))
      }
    historyMenu = PaperMenu(titles: titles, enabled: !history.isEmpty, anchor: historyButton) {
      [weak self] index in
      guard let self, history.indices.contains(index) else { return }
      editor.string = history[index]
    }
    historyMenu?.show()
  }
  func requestDisconnect() { disconnect() }
  @objc private func disconnect() {
    guard !busy else { return }
    cancelDDL()
    ddlCache.removeAll()
    ddlCacheEpoch += 1
    setBusy(true)
    Task { [weak self] in
      guard let self else { return }
      do {
        try await engine.disconnect(id: sessionID)
        setBusy(false)
        onDisconnect?()
      } catch {
        setBusy(false)
        Theme.error(error, window: window)
      }
    }
  }
}
