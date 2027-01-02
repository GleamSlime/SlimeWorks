import UIKit
import UniformTypeIdentifiers

/// SlimeWorks 分享扩展：把系统分享面板里的文本 / 链接快捷写入 App Group 剪切板缓存，
/// 键盘扩展「剪切板」浮层可立即读取并上屏（无需先打开主应用）。
///
/// 只写 `ime_clipboard_cache.json`（与主应用共享的本地只读缓存），不联网、不读写密钥。
final class ShareViewController: UIViewController {
    private let card = UIView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let primaryButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)

    private var pendingText: String?
    private var didAutoSync = false
    private var synced = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.secondarySystemBackground
        buildUI()
        loadSharedContent()
    }

    private func buildUI() {
        card.backgroundColor = .systemBackground
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        titleLabel.text = "同步到 SlimeWorks 剪切板"
        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0

        statusLabel.text = "正在读取分享内容…"
        statusLabel.font = .systemFont(ofSize: 14)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0

        var config = UIButton.Configuration.filled()
        config.title = "保存到剪切板"
        config.cornerStyle = .capsule
        primaryButton.configuration = config
        primaryButton.addTarget(self, action: #selector(primaryTapped), for: .touchUpInside)

        var cancelConfig = UIButton.Configuration.plain()
        cancelConfig.title = "取消"
        cancelButton.configuration = cancelConfig
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, statusLabel, primaryButton, cancelButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            card.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
        ])
    }

    // MARK: - 读取分享内容

    private func loadSharedContent() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finishLoading(text: nil, failure: "没有可读取的分享内容")
            return
        }
        let providers = items.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else {
            finishLoading(text: nil, failure: "没有可读取的分享内容")
            return
        }
        load(from: providers, index: 0)
    }

    private func load(from providers: [NSItemProvider], index: Int) {
        guard index < providers.count else {
            finishLoading(text: nil, failure: "仅支持文本或链接（图片请在主应用内复制）")
            return
        }
        let provider = providers[index]
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] item, _ in
                let text = ShareViewController.text(from: item)
                DispatchQueue.main.async {
                    if let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self?.finishLoading(text: text, failure: nil)
                    } else {
                        self?.load(from: providers, index: index + 1)
                    }
                }
            }
            return
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] item, _ in
                let text = ShareViewController.text(from: item)
                DispatchQueue.main.async {
                    if let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self?.finishLoading(text: text, failure: nil)
                    } else {
                        self?.load(from: providers, index: index + 1)
                    }
                }
            }
            return
        }
        load(from: providers, index: index + 1)
    }

    private static func text(from item: NSSecureCoding?) -> String? {
        if let string = item as? String { return string }
        if let url = item as? URL { return url.absoluteString }
        if let url = item as? NSURL { return url.absoluteString }
        if let data = item as? Data { return String(data: data, encoding: .utf8) }
        return nil
    }

    private func finishLoading(text: String?, failure: String?) {
        guard let text = text, let trimmed = normalized(text) else {
            statusLabel.text = failure ?? "没有可读取的分享内容"
            primaryButton.isEnabled = false
            primaryButton.alpha = 0.4
            return
        }
        pendingText = trimmed
        statusLabel.text = "「\(String(trimmed.prefix(48)))」\n保存后可直接在 SlimeWorks 键盘的剪切板中使用。"
        if !didAutoSync {
            didAutoSync = true
            syncAndShowResult()
        }
    }

    private func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= ClipboardShareMerger.maxTextBytes else { return nil }
        return trimmed
    }

    // MARK: - 动作

    @objc private func primaryTapped() {
        if synced {
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        } else {
            syncAndShowResult()
        }
    }

    @objc private func cancelTapped() {
        extensionContext?.cancelRequest(withError: NSError(domain: "SlimeWorksShare", code: NSUserCancelledError))
    }

    private func syncAndShowResult() {
        guard let text = pendingText else { return }
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ImeSharedConfig.appGroupIdentifier
        ) else {
            statusLabel.text = "未配置 App Group 容器，无法写入剪切板缓存。"
            return
        }
        let url = container.appendingPathComponent(ImeSharedConfig.clipboardCacheFileName)
        let existing = try? Data(contentsOf: url)
        let device = UIDevice.current.name
        guard let merged = ClipboardShareMerger.merge(existingData: existing, text: text, nowMs: nowMs, sourceDevice: device) else {
            statusLabel.text = "内容过长（超过 256KB），无法保存。"
            return
        }
        do {
            try merged.write(to: url, options: .atomic)
            synced = true
            statusLabel.text = "已同步到 SlimeWorks 键盘剪切板。\n返回后在键盘顶部工具栏点「剪切板」即可上屏。"
            var config = UIButton.Configuration.filled()
            config.title = "完成"
            config.cornerStyle = .capsule
            primaryButton.configuration = config
        } catch {
            statusLabel.text = "写入剪切板缓存失败：\(error.localizedDescription)"
        }
    }
}
