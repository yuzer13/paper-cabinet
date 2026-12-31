// Paper cabinet for Mac: a window that shows the app's pages and does, on their behalf, the few things a page cannot do itself.
// The pages may only reach the library folder and folders the reader picked. There is no way for them to run a command of their own.
import Cocoa
import CryptoKit
import Security
import UniformTypeIdentifiers
import WebKit

let info = Bundle.main.infoDictionary ?? [:]
let appVersion = info["CFBundleShortVersionString"] as? String ?? "0"
let repo = info["CabinetRepository"] as? String ?? ""
let store = UserDefaults.standard

struct Fault: Error, LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

#if LOCALTEST
// Only in the test copy: its settings sit beside it, so it never touches a real library, and it survives being reopened.
let env = (try? JSONSerialization.jsonObject(with: Data(contentsOf: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("test.json")))) as? [String: String] ?? [:]
let homeFolder = env["CABINET_HOME"]!
let feedURL = URL(string: env["CABINET_FEED"] ?? "http://127.0.0.1:1/")!
let claudeURL = URL(string: env["CABINET_CLAUDE"] ?? "http://127.0.0.1:1/")!
#else
let homeFolder = NSHomeDirectory()
let feedURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")
    ?? URL(string: "https://api.github.com/")!
let claudeURL = URL(string: "https://api.anthropic.com/v1/messages")!
#endif

// MARK: - Folders and files

enum Files {
    static let documents = ["pdf", "doc", "docx", "rtf", "odt", "txt", "md", "tex", "hwp", "hwpx"]

    static var roots: [String] {
        get { [homeFolder + "/Desktop/Paper cabinet"] + (store.stringArray(forKey: "folders") ?? []) }
    }
    static func allow(_ folder: String) {
        let f = resolved(folder)
        var list = store.stringArray(forKey: "folders") ?? []
        if !list.contains(f) { list.append(f); store.set(list, forKey: "folders") }
    }
    /// The true place of a path, following links in the part of it that exists.
    static func resolved(_ path: String) -> String {
        var head = (path as NSString).standardizingPath, tail: [String] = []
        while head != "/" {
            if let r = realpath(head, nil) {
                defer { free(r) }
                return ([String(cString: r)] + tail).joined(separator: "/")
            }
            tail.insert((head as NSString).lastPathComponent, at: 0)
            head = (head as NSString).deletingLastPathComponent
        }
        return "/" + tail.joined(separator: "/")
    }
    static func open(_ given: Any?, root allowRoot: Bool = true, itself: Bool = false) throws -> String {
        guard var p = given as? String, !p.isEmpty, !p.contains("\0") else { throw Fault("EINVAL: no path") }
        if p == "~" || p.hasPrefix("~/") { p = homeFolder + p.dropFirst() }
        guard p.hasPrefix("/"), !p.components(separatedBy: "/").contains("..") else { throw Fault("EINVAL: \(p)") }
        // "itself": the entry with this name, for moving it or giving it this name, rather than what it stands for
        let r = itself ? resolved((p as NSString).deletingLastPathComponent) + "/" + (p as NSString).lastPathComponent : resolved(p)
        for root in roots.map(resolved) where r.hasPrefix(root + "/") || (allowRoot && r == root) { return r }
        throw Fault("EPERM: Paper cabinet may not use this folder until you choose it.")
    }
    static func check<T>(_ path: String, _ work: () throws -> T) throws -> T {
        do { return try work() } catch {
            let e = error as NSError
            let missing = e.code == NSFileReadNoSuchFileError || e.code == NSFileNoSuchFileError
            throw Fault((missing ? "ENOENT: " : "EIO: ") + e.localizedDescription)
        }
    }

    static func run(_ op: String, _ a: [Any]) throws -> Any? {
        let fm = FileManager.default, arg: (Int) -> Any? = { $0 < a.count ? a[$0] : nil }
        switch op {
        case "exists": return fm.fileExists(atPath: try open(arg(0)))
        case "realpath":
            let p = try open(arg(0))
            guard fm.fileExists(atPath: p) else { throw Fault("ENOENT: \(p)") }
            return p
        case "read":
            let p = try open(arg(0))
            return try check(p) { try Data(contentsOf: URL(fileURLWithPath: p)).base64EncodedString() }
        case "write":
            let p = try open(arg(0), root: false)
            guard let s = arg(1) as? String, let d = Data(base64Encoded: s) else { throw Fault("EINVAL: data") }
            return try check(p) { try d.write(to: URL(fileURLWithPath: p), options: .atomic); return nil }
        case "mkdir":
            let p = try open(arg(0))
            return try check(p) { try fm.createDirectory(atPath: p, withIntermediateDirectories: true); return nil }
        case "readdir":
            let p = try open(arg(0))
            return try check(p) {
                try fm.contentsOfDirectory(at: URL(fileURLWithPath: p), includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey]).map {
                    let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
                    return ["name": $0.lastPathComponent, "isFile": v?.isRegularFile ?? false, "isDirectory": v?.isDirectory ?? false] as [String: Any]
                }
            }
        case "stat":
            let p = try open(arg(0))
            return try check(p) {
                let v = try fm.attributesOfItem(atPath: p)
                return ["size": (v[.size] as? NSNumber)?.doubleValue ?? 0, "mtimeMs": ((v[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000]
            }
        case "rename", "copyFile":
            let move = op == "rename", p = try open(arg(0), root: false, itself: move), q = try open(arg(1), root: false, itself: move)
            return try check(p) {
                if op == "copyFile" {
                    try Data(contentsOf: URL(fileURLWithPath: p)).write(to: URL(fileURLWithPath: q), options: .atomic)
                } else if Foundation.rename(p, q) != 0 {
                    throw Fault(errno == ENOENT ? "ENOENT: \(p)" : "EIO: \(String(cString: strerror(errno)))")
                }
                return nil
            }
        case "rm":  // only the app's own scratch file; everything else goes to the Trash
            let p = try open(arg(0), root: false)
            guard p.hasSuffix("/_Paper cabinet data/doi.tmp") else { throw Fault("EPERM: \(p)") }
            try? fm.removeItem(atPath: p)
            return nil
        case "trash":
            let p = try open(arg(0), root: false, itself: true)
            #if LOCALTEST
            return try check(p) { try fm.moveItem(atPath: p, toPath: homeFolder + "/Trash/\(UUID().uuidString) " + (p as NSString).lastPathComponent); return nil }
            #else
            return try check(p) { try fm.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil); return nil }
            #endif
        case "openPath":
            let p = try open(arg(0))
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: p, isDirectory: &dir) else { throw Fault("ENOENT: \(p)") }
            let ext = (p as NSString).pathExtension.lowercased()
            guard documents.contains(ext) || (dir.boolValue && ext != "app") else { throw Fault("EPERM: \(p)") }
            DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            return nil
        case "showItem":
            let p = try open(arg(0))
            DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
            return nil
        case "toText":
            let p = try open(arg(0))
            guard ["doc", "docx", "rtf", "odt"].contains((p as NSString).pathExtension.lowercased()) else { throw Fault("EPERM: \(p)") }
            return try tool("/usr/bin/textutil", ["-convert", "txt", "-stdout", "-encoding", "UTF-8", p])
        default: throw Fault("ENOSYS: \(op)")
        }
    }
    static func tool(_ path: String, _ args: [String]) throws -> String {
        let t = Process(), out = Pipe()
        t.executableURL = URL(fileURLWithPath: path); t.arguments = args
        t.standardOutput = out; t.standardError = FileHandle.nullDevice
        try t.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        t.waitUntilExit()
        guard t.terminationStatus == 0 else { throw Fault("EIO: \((path as NSString).lastPathComponent) failed") }
        return String(decoding: d, as: UTF8.self)
    }
}

// MARK: - Claude

enum Claude {
    static let models = [("claude-opus-5-6", "Opus 5.6, the most careful"), ("claude-sonnet-5-6", "Sonnet 5.6, about half the price"), ("claude-haiku-5-5", "Haiku 5.5, fastest and cheapest")]
    static var model: String {
        let m = store.string(forKey: "model") ?? ""
        return models.contains { $0.0 == m } ? m : models[0].0
    }
    // The key is kept in the Mac's keychain and is never handed to the pages.
    #if LOCALTEST
    static let place = env["CABINET_CHAIN"] ?? "paper-cabinet.mac.test"
    #else
    static let place = "paper-cabinet.mac"
    #endif
    static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: place, kSecAttrAccount as String: "Claude API key"]
    private static var held: String?
    static var key: String? {
        if let held { return held }
        var out: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        held = String(decoding: d, as: UTF8.self)
        return held
    }
    static func keep(_ key: String?) throws {
        SecItemDelete(item as CFDictionary)
        held = nil
        guard let key else { return }
        let s = SecItemAdd(item.merging([kSecValueData as String: Data(key.utf8), kSecAttrLabel as String: "Paper cabinet: Claude API key"]) { $1 } as CFDictionary, nil)
        guard s == errSecSuccess else { throw Fault("The key could not be saved in the keychain (\(s)).") }
        held = key
    }

    struct Problem: Error { let code: String, message: String }
    static func problem(_ status: Int, _ body: [String: Any]) -> Problem {
        let e = body["error"] as? [String: Any], type = e?["type"] as? String ?? "", said = e?["message"] as? String ?? ""
        if said.lowercased().contains("credit balance") || status == 402 || type == "billing_error" { return Problem(code: "no_credit", message: "Your Claude API account has no credit left. Add some at platform.claude.com, under Billing.") }
        if status == 401 || type == "authentication_error" { return Problem(code: "bad_key", message: "Claude did not accept the key. Check it in the menu Paper cabinet, AI Settings.") }
        if status == 429 || type == "rate_limit_error" { return Problem(code: "busy", message: "Your Claude API limit is reached for now. Wait a little, then try again.") }
        if status >= 500 || type == "overloaded_error" || type == "api_error" { return Problem(code: "busy", message: "Claude is busy right now. Try again in a moment.") }
        return Problem(code: "upstream_error", message: said.isEmpty ? "Claude did not answer." : "Claude could not answer: \(said)")
    }

    static func ask(_ messages: Any, said: @escaping @MainActor (String) -> Void) async throws -> [String: Any] {
        guard let key else { throw Problem(code: "no_key", message: "Choose Ollama (free) or add your Claude API key first: menu Paper cabinet, AI Settings.") }
        var body: [String: Any] = ["model": model, "max_tokens": 64000, "stream": true, "messages": messages, "thinking": ["type": "adaptive"], "output_config": ["effort": "medium"]]
        var r = URLRequest(url: claudeURL, timeoutInterval: 300)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if !model.contains("haiku") {  // if one model declines by mistake, another may answer
            body["fallbacks"] = "default"
            r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, reply) = try await URLSession.shared.bytes(for: r)
        let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            var d = Data()
            for try await b in bytes { d.append(b); if d.count > 100_000 { break } }
            throw problem(status, (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:])
        }
        var text = "", stop = "", ended = false, shown = Date.distantPast
        do {
            for try await line in bytes.lines where line.hasPrefix("data:") {
                guard let e = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any] else { continue }
                switch e["type"] as? String {
                case "content_block_delta":
                    guard let d = e["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String else { continue }
                    text += t
                    if Date().timeIntervalSince(shown) > 0.08 { shown = Date(); await said(text) }
                case "message_delta": stop = (e["delta"] as? [String: Any])?["stop_reason"] as? String ?? stop
                case "message_stop": ended = true
                case "error": throw problem(0, e)
                default: break
                }
            }
        } catch { await said(text); throw error }  // keep what had arrived
        try Task.checkCancellation()
        if stop == "refusal" { throw Problem(code: "refused", message: "Claude declined this one. Try other words.") }
        guard ended else { await said(text); throw Problem(code: "upstream_error", message: "The connection to Claude was cut off. Try again.") }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem(code: "empty_completion", message: "Claude gave no answer. Try again.") }
        await said(text)
        return ["text": text, "truncated": stop == "max_tokens" || stop == "model_context_window_exceeded"]
    }
}

// MARK: - Ollama

/// Models that run on this Mac, through the Ollama app. Nothing here can reach another computer; Ollama itself can, for models it marks as online.
enum Ollama {
    #if LOCALTEST
    static let base = URL(string: env["CABINET_OLLAMA"] ?? "http://127.0.0.1:1/")!
    #else
    static let base = URL(string: "http://127.0.0.1:11434/")!
    #endif
    static var chosen: Bool { store.string(forKey: "ai") == "ollama" }
    static var model: String { store.string(forKey: "ollamaModel") ?? "" }
    static let off = Claude.Problem(code: "ai_off", message: "Ollama is not running. Open the Ollama app, then try again.")

    struct Model { let name: String, online: Bool }

    static func call(_ path: String, _ body: [String: Any]? = nil, wait: TimeInterval = 8) throws -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: wait)
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return r
    }
    static func object(_ r: URLRequest) async throws -> [String: Any] {
        let got: (Data, URLResponse)
        do { got = try await URLSession.shared.data(for: r) } catch let e as URLError where e.code != .cancelled { throw off }
        let j = (try? JSONSerialization.jsonObject(with: got.0)) as? [String: Any] ?? [:]
        let status = (got.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw problem(status, j) }
        return j
    }
    static func online(_ m: [String: Any], _ name: String) -> Bool {
        !((m["remote_host"] as? String ?? "") + (m["remote_model"] as? String ?? "")).isEmpty || name.hasSuffix(":cloud") || name.hasSuffix("-cloud")
    }
    static func models() async throws -> [Model] {
        (try await object(call("api/tags"))["models"] as? [[String: Any]] ?? []).compactMap {
            guard let n = $0["name"] as? String, !n.lowercased().contains("embed") else { return nil }
            return Model(name: n, online: online($0, n))
        }
    }
    static func abilities() async throws -> [String] { try await object(call("api/show", ["model": model]))["capabilities"] as? [String] ?? [] }

    static func problem(_ status: Int, _ j: [String: Any]) -> Claude.Problem {
        let said = j["error"] as? String ?? "", low = said.lowercased()
        if low.contains("context") && (low.contains("exceed") || low.contains("length")) { return .init(code: "too_long", message: "This part is too long for the chosen Ollama model. Ask about one sentence instead.") }
        if low.contains("memory") { return .init(code: "no_memory", message: "This Mac does not have enough free memory for “\(model)”. Close other apps, or choose a smaller model in AI Settings.") }
        if status == 404 || low.contains("not found") { return .init(code: "no_model", message: "Ollama does not have “\(model)” any more. Choose a model in the menu Paper cabinet, AI Settings.") }
        if status == 401 || status == 403 { return .init(code: "no_access", message: "“\(model)” runs online and Ollama did not allow it. Sign in to the Ollama app, or choose a model that runs on this Mac.") }
        if status == 429 || status == 503 { return .init(code: "busy", message: "Ollama is busy right now. Try again in a moment.") }
        return .init(code: "upstream_error", message: said.isEmpty ? "Ollama did not answer." : "Ollama could not answer: \(said)")
    }

    /// The room this question needs. Ollama's own default is often 4096 tokens, and it would drop what does not fit without saying so.
    static func room(_ chars: String, pictures: Int, answer: Int) -> Int {
        let ascii = chars.utf8.filter { $0 < 128 }.count, other = chars.unicodeScalars.filter { !$0.isASCII }.count
        let need = ascii / 3 + other * 3 / 2 + pictures * 1500 + answer + 256
        return [8192, 16384, 32768].first { $0 >= need } ?? 65536
    }
    static func visible(_ t: String) -> String {  // some models write their thinking into the answer
        guard t.drop(while: \.isWhitespace).hasPrefix("<think>") else { return t }
        guard let end = t.range(of: "</think>") else { return "" }
        return String(t[end.upperBound...].drop(while: \.isWhitespace))
    }

    static func ask(_ messages: [[String: Any]], quick: Bool, json: Bool, said: @escaping @MainActor (String) -> Void) async throws -> [String: Any] {
        guard !model.isEmpty else { throw Claude.Problem(code: "no_model", message: "Choose an Ollama model first: menu Paper cabinet, AI Settings.") }
        var all = "", pictures = 0
        let sent: [[String: Any]] = messages.map { m in
            var text = m["content"] as? String ?? "", images: [String] = []
            for b in m["content"] as? [[String: Any]] ?? [] {
                if let t = b["text"] as? String { text += t }
                if let s = b["source"] as? [String: Any], let d = s["data"] as? String { images.append(d) }
            }
            all += text; pictures += images.count
            var out: [String: Any] = ["role": m["role"] as? String ?? "user", "content": text]
            if !images.isEmpty { out["images"] = images }
            return out
        }
        let can = try await abilities()
        if pictures > 0, !can.contains("vision") { throw Claude.Problem(code: "no_pictures", message: "“\(model)” cannot read pictures. Choose an Ollama model with vision in AI Settings.") }
        let answer = !quick && can.contains("thinking") ? 8192 : 4096  // thinking counts towards this
        var body: [String: Any] = ["model": model, "messages": sent, "stream": true, "truncate": false, "options": ["num_ctx": room(all, pictures: pictures, answer: answer), "num_predict": answer]]
        if json { body["format"] = "json" }
        if quick, can.contains("thinking") { body["think"] = false }
        let bytes: URLSession.AsyncBytes, reply: URLResponse
        // the first answer can take minutes while a model is loaded
        do { (bytes, reply) = try await URLSession.shared.bytes(for: call("api/chat", body, wait: 900)) } catch let e as URLError where e.code != .cancelled { throw off }
        let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        var text = "", stop = "", ended = false, shown = Date.distantPast
        do {
            for try await line in bytes.lines {
                guard let e = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
                if status != 200 || e["error"] != nil { throw problem(status, e) }
                text += (e["message"] as? [String: Any])?["content"] as? String ?? ""
                if Date().timeIntervalSince(shown) > 0.08 { shown = Date(); await said(visible(text)) }
                if e["done"] as? Bool == true { ended = true; stop = e["done_reason"] as? String ?? "" }
            }
        } catch { await said(visible(text)); throw error }
        try Task.checkCancellation()
        guard status == 200 else { throw problem(status, [:]) }
        text = visible(text)
        await said(text)
        guard ended else { throw Claude.Problem(code: "upstream_error", message: "Ollama stopped before it finished. Try again.") }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Claude.Problem(code: "empty_completion", message: stop == "length" ? "The model ran out of room while thinking. Try again, or choose another model." : "Ollama gave no answer. Try again.") }
        return ["text": text, "truncated": stop == "length"]
    }
}

// MARK: - The settings window for both

@MainActor
final class AISettings: NSObject {
    let who = NSPopUpButton(), key = NSSecureTextField(), claudeModel = NSPopUpButton(), keyButton = NSButton(), localModel = NSPopUpButton(), again = NSButton(), get = NSButton()
    let note = NSTextField(wrappingLabelWithString: ""), alert = NSAlert(), view = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 216))
    var found: [Ollama.Model] = [], trouble: String?

    func run() -> Bool {
        alert.messageText = "AI settings"
        alert.informativeText = "Questions, sorting and text repair need an AI. Everything else works without one."
        func put(_ v: NSView, _ y: CGFloat, _ h: CGFloat, x: CGFloat = 0, w: CGFloat = 380) { v.frame = NSRect(x: x, y: y, width: w, height: h); view.addSubview(v) }
        put(who, 188, 26); who.addItems(withTitles: ["Claude: best answers, paid", "Ollama: free, runs on this Mac"])
        who.selectItem(at: Ollama.chosen ? 1 : 0); who.target = self; who.action = #selector(changed); who.setAccessibilityLabel("Which AI")
        put(key, 154, 24); key.setAccessibilityLabel("Claude API key")
        put(claudeModel, 122, 26); claudeModel.addItems(withTitles: Claude.models.map { $0.1 }); claudeModel.setAccessibilityLabel("Claude model")
        claudeModel.selectItem(at: Claude.models.firstIndex { $0.0 == Claude.model } ?? 0)
        put(keyButton, 88, 28, w: 150)
        put(localModel, 152, 26); localModel.target = self; localModel.action = #selector(changed); localModel.setAccessibilityLabel("Ollama model")
        put(again, 118, 28, w: 120); again.title = "Look again"; put(get, 118, 28, x: 126, w: 150); get.title = "Get Ollama"
        for b in [keyButton, again, get] { b.bezelStyle = .rounded; b.target = self }
        keyButton.action = #selector(keyPressed); again.action = #selector(look); get.action = #selector(getOllama)
        put(note, 0, 82); note.font = .systemFont(ofSize: 12); note.textColor = .secondaryLabelColor
        alert.accessoryView = view
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        draw(); look()
        guard alert.runModal() == .alertFirstButtonReturn else { return Ollama.chosen || Claude.key != nil }
        if who.indexOfSelectedItem == 1 {
            guard found.indices.contains(localModel.indexOfSelectedItem) else { return Ollama.chosen || Claude.key != nil }
            store.set("ollama", forKey: "ai"); store.set(found[localModel.indexOfSelectedItem].name, forKey: "ollamaModel")
        } else {
            store.set("claude", forKey: "ai"); store.set(Claude.models[max(0, claudeModel.indexOfSelectedItem)].0, forKey: "model")
            let k = key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty { do { try Claude.keep(k) } catch { delegate.tell("The key was not saved", error.localizedDescription) } }
        }
        return Ollama.chosen || Claude.key != nil
    }
    func draw() {
        let local = who.indexOfSelectedItem == 1, has = !local && Claude.key != nil
        for v in [key, claudeModel, keyButton] as [NSView] { v.isHidden = local }
        for v in [localModel, again, get] as [NSView] { v.isHidden = !local }
        key.placeholderString = has ? "A key is saved. Paste another to replace it." : "Paste your API key"
        keyButton.title = has ? "Remove saved key" : "Get a key"
        localModel.isEnabled = !found.isEmpty
        alert.buttons.first?.isEnabled = !local || !found.isEmpty
        if !local {
            note.stringValue = "You pay Anthropic for what you use, separately from any Claude subscription. Text from the paper is sent to Claude when you use it. The key is kept in this Mac’s keychain. Never share it."
        } else if let trouble {
            note.stringValue = trouble
        } else if found.indices.contains(localModel.indexOfSelectedItem), found[localModel.indexOfSelectedItem].online {
            note.stringValue = "This model runs on Ollama’s servers, not on this Mac: text from your papers is sent there, and limits or costs may apply."
        } else {
            note.stringValue = "Free, and text from your papers stays on this Mac. Answers are usually weaker and slower than Claude’s, above all for formulas, long sections and Korean. Check them against the paper."
        }
    }
    @objc func changed() { draw() }
    @objc func getOllama() { NSWorkspace.shared.open(URL(string: "https://ollama.com/download")!) }
    @objc func keyPressed() {
        if Claude.key != nil { try? Claude.keep(nil); draw() } else { NSWorkspace.shared.open(URL(string: "https://platform.claude.com/settings/keys")!) }
    }
    @objc func look() {
        Task {
            let before = found.indices.contains(localModel.indexOfSelectedItem) ? found[localModel.indexOfSelectedItem].name : Ollama.model
            do {
                found = try await Ollama.models()
                trouble = found.isEmpty ? "Ollama is running but has no models yet. Download one in the Ollama app, then click Look again." : nil
            } catch { found = []; trouble = "Ollama is not running. If you have it, open it and click Look again. If not, click Get Ollama, install it, and download a model there. 16 GB of memory or more works best." }
            localModel.removeAllItems()
            for m in found { localModel.menu?.addItem(NSMenuItem(title: m.name + (m.online ? " (online)" : ""), action: nil, keyEquivalent: "")) }
            if let i = found.firstIndex(where: { $0.name == before }) { localModel.selectItem(at: i) }
            draw()
        }
    }
}

// MARK: - Updates

enum Updates {
    struct Release { let version: String, page: URL?, zip: URL, size: Int, digest: String, notes: String }

    static func newer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    static func latest() async throws -> Release? {
        #if !LOCALTEST
        guard repo.contains("/") else { throw Fault("This copy was not made for updates. Download the app from its GitHub page.") }
        #endif
        var r = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("Paper-cabinet", forHTTPHeaderField: "User-Agent")
        let (d, reply) = try await URLSession.shared.data(for: r)
        let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }  // nothing released yet
        guard status == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let tag = j["tag_name"] as? String else { throw Fault("GitHub did not answer (\(status)). Try again later.") }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard version.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil, newer(version, than: appVersion) else { return nil }
        guard let a = (j["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == "Paper-cabinet.zip" }), let u = (a["browser_download_url"] as? String).flatMap(URL.init(string:)), let digest = a["digest"] as? String, digest.hasPrefix("sha256:") else { return nil }
        #if !LOCALTEST
        guard u.scheme == "https", u.host == "github.com" else { throw Fault("The update points to an unknown address.") }
        #endif
        return Release(version: version, page: (j["html_url"] as? String).flatMap(URL.init(string:)), zip: u, size: a["size"] as? Int ?? 0, digest: String(digest.dropFirst(7)), notes: j["body"] as? String ?? "")
    }

    /// Fetches the new app, checks that it is whole and really this app, and puts it in the old one's place.
    static func install(_ r: Release) async throws {
        let fm = FileManager.default, here = Bundle.main.bundleURL
        guard !here.path.contains("/AppTranslocation/"), fm.isWritableFile(atPath: here.deletingLastPathComponent().path) else { throw Fault("Quit Paper cabinet, move it to your Applications folder, open it from there, and update again.") }
        let (got, reply) = try await URLSession.shared.download(from: r.zip)
        defer { try? fm.removeItem(at: got) }
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw Fault("The update could not be downloaded.") }
        let sum = SHA256.hash(data: try Data(contentsOf: got, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard sum == r.digest.lowercased() else { throw Fault("The download was damaged, so it was not used. Try again.") }
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: here, create: true)
        defer { try? fm.removeItem(at: work) }
        _ = try Files.tool("/usr/bin/ditto", ["-x", "-k", got.path, work.path])
        guard let new = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }), let b = Bundle(url: new), b.bundleIdentifier == Bundle.main.bundleIdentifier, b.infoDictionary?["CFBundleShortVersionString"] as? String == r.version else { throw Fault("The download is not the expected version, so it was not used.") }
        do { _ = try Files.tool("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path]) } catch { throw Fault("The download did not pass its check, so it was not used.") }
        let old = work.appendingPathComponent("previous")
        do {
            try fm.moveItem(at: here, to: old)
            do { try fm.moveItem(at: new, to: here) } catch { try fm.moveItem(at: old, to: here); throw error }
        } catch { throw Fault("macOS did not let the app replace itself. Download the new version from its GitHub page; your papers and notes stay as they are.") }
    }
    static func reopen() {
        let t = Process()
        t.executableURL = URL(fileURLWithPath: "/bin/sh")
        t.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open \"$1\"", String(getpid()), Bundle.main.bundlePath]
        try? t.run()
    }
}

// MARK: - The app's own pages

final class Pages: NSObject, WKURLSchemeHandler {
    static let libraries = "https://cdnjs.cloudflare.com/ajax/libs/mathjax/3.2.2/ https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/"
    func webView(_ w: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!, name = url.lastPathComponent, kinds = ["html": "text/html", "js": "text/javascript"]
        guard url.host == "app", let kind = kinds[url.pathExtension], url.path == "/" + name, let file = Bundle.main.url(forResource: "app/" + name, withExtension: nil), let d = try? Data(contentsOf: file) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        var head = ["Content-Type": kind + "; charset=utf-8", "Cache-Control": "no-store"]
        if kind == "text/html" {
            let s = String(decoding: d, as: UTF8.self), found = try! NSRegularExpression(pattern: "<script>([\\s\\S]*?)</script>").matches(in: s, range: NSRange(s.startIndex..., in: s))
            let sums = found.map { "'sha256-" + Data(SHA256.hash(data: Data(s[Range($0.range(at: 1), in: s)!].utf8))).base64EncodedString() + "'" }.joined(separator: " ")
            head["Content-Security-Policy"] = "default-src 'none'; script-src cabinet: \(Pages.libraries) \(sums); style-src 'unsafe-inline' https://fonts.googleapis.com; font-src https://fonts.gstatic.com data:; img-src blob: data:; connect-src blob: data:; worker-src blob:; form-action 'none'; base-uri 'none'"
        }
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: head)!)
        task.didReceive(d)
        task.didFinish()
    }
    func webView(_ w: WKWebView, stop task: WKURLSchemeTask) {}
}

@MainActor
final class App: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandlerWithReply {
    var window: NSWindow!, web: WKWebView!
    var asks: [String: Task<Void, Never>] = [:], offered: Updates.Release?, askedForKey = false, updating = false
    let disk = DispatchQueue(label: "files", qos: .userInitiated, attributes: .concurrent)

    func applicationDidFinishLaunching(_ n: Notification) {
        menus()
        let c = WKWebViewConfiguration()
        c.preferences.inactiveSchedulingPolicy = .none  // keep adding papers while another window is in front
        c.setURLSchemeHandler(Pages(), forURLScheme: "cabinet")
        c.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "cabinet")
        web = WKWebView(frame: .zero, configuration: c)
        nameAI()
        web.navigationDelegate = self; web.uiDelegate = self
        // macOS nearly stops a page whose window is covered by another. Papers should go on being added there.
        if web.responds(to: Selector(("_setWindowOcclusionDetectionEnabled:"))) { web.setValue(false, forKey: "windowOcclusionDetectionEnabled") }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Paper cabinet"; window.contentView = web; window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 480, height: 480)
        window.center(); window.setFrameAutosaveName("main")
        web.load(URLRequest(url: URL(string: "cabinet://app/index.html")!))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        look()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in Task { @MainActor in self.look() } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        // what was typed in the last second is written before the app goes
        var answered = false
        let go: @MainActor () -> Void = { if !answered { answered = true; NSApp.reply(toApplicationShouldTerminate: true) } }
        web.callAsyncJavaScript("await window.cabinet?.flush()", arguments: [:], in: nil, in: .page) { _ in go() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { go() }
        return .terminateLater
    }

    // MARK: requests from the pages
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage, replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard m.frameInfo.isMainFrame, m.frameInfo.securityOrigin.protocol == "cabinet", let b = m.body as? [String: Any], let op = b["op"] as? String else { return reply(nil, "EPERM: not allowed") }
        let a = b["a"] as? [Any] ?? []
        switch op {
        case "chooseFolder":
            let p = NSOpenPanel()
            p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
            p.message = a.first as? String ?? ""; p.prompt = "Choose"
            p.beginSheetModal(for: window) { r in
                guard r == .OK, let f = p.url?.path else { return reply("", nil) }
                Files.allow(f); reply(Files.resolved(f), nil)
            }
        case "copy":
            NSPasteboard.general.clearContents()
            reply(NSPasteboard.general.setString(a.first as? String ?? "", forType: .string), nil)
        case "crossref":
            Task { do { reply(try await self.crossref(a.first as? String ?? ""), nil) } catch { reply(nil, error.localizedDescription) } }
        case "ask": ask(a, reply)
        case "stop": asks[a.first as? String ?? ""]?.cancel(); reply(nil, nil)
        case "aiSettings": reply(settings(), nil)
        case "pictures":  // how many pictures may go with a question
            Task { reply(Ollama.chosen ? ((try? await Ollama.abilities())?.contains("vision") == true ? 2 : 0) : 6, nil) }
        case "privacy":
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
            reply(nil, nil)
        case "update": update(reply)
        case "releasePage":
            if let p = offered?.page, p.scheme == "https", p.host == "github.com" { NSWorkspace.shared.open(p) }
            reply(nil, nil)
        #if LOCALTEST
        case "mouse":  // [down|drag|up, x, y] in the page
            let kind: NSEvent.EventType = ["down": .leftMouseDown, "drag": .leftMouseDragged][a[0] as! String] ?? .leftMouseUp
            let p = web.convert(NSPoint(x: a[1] as! Double, y: web.isFlipped ? a[2] as! Double : web.bounds.height - (a[2] as! Double)), to: nil)
            window.sendEvent(NSEvent.mouseEvent(with: kind, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            reply(nil, nil)
        case "shot":
            web.takeSnapshot(with: nil) { im, _ in self.png(im, a[0] as! String); reply(nil, nil) }
        case "settingsShot":  // [name, which AI, which model, save]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                func find<T: NSView>(_ v: NSView, _ t: T.Type) -> [T] { (v as? T).map { [$0] } ?? v.subviews.flatMap { find($0, t) } }
                let pops = find(NSApp.modalWindow!.contentView!, NSPopUpButton.self)
                func pick(_ p: NSPopUpButton, _ i: Int) { p.selectItem(at: i); p.sendAction(p.action, to: p.target) }
                if a.count > 1 { pick(pops[0], a[1] as! Int) }
                if a.count > 2, pops[2].numberOfItems > a[2] as! Int { pick(pops[2], a[2] as! Int) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let v = NSApp.modalWindow!.contentView!, r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: r); let im = NSImage(size: v.bounds.size); im.addRepresentation(r); self.png(im, a[0] as! String)
                NSApp.stopModal(withCode: a.count > 3 && a[3] as? Bool == true ? .alertFirstButtonReturn : .abort)
            }
            reply(settings(), nil)
        #endif
        default:
            disk.async {
                let r = Result { try Files.run(op, a) }
                DispatchQueue.main.async {
                    switch r { case .success(let v): reply(v, nil); case .failure(let e): reply(nil, e.localizedDescription) }
                }
            }
        }
    }
    func crossref(_ doi: String) async throws -> String {
        guard doi.range(of: #"^10\.\d{4,9}/\S{1,200}$"#, options: .regularExpression) != nil, let q = doi.addingPercentEncoding(withAllowedCharacters: .alphanumerics), let u = URL(string: "https://api.crossref.org/works/" + q) else { throw Fault("EINVAL: DOI") }
        let (d, r) = try await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 8))
        guard (r as? HTTPURLResponse)?.statusCode == 200, d.count < 5_000_000 else { throw Fault("ENOENT: DOI") }
        return String(decoding: d, as: UTF8.self)
    }
    func ask(_ a: [Any], _ reply: @escaping (Any?, String?) -> Void) {
        guard a.count >= 2, let id = a[0] as? String, let messages = a[1] as? [[String: Any]] else { return reply(nil, "EINVAL: question") }
        let hint = a.count > 2 ? a[2] as? [String: Any] ?? [:] : [:]
        if !Ollama.chosen, Claude.key == nil, !askedForKey { askedForKey = true; _ = settings() }
        asks[id] = Task {
            var last = ""
            do {
                let said: @MainActor (String) -> Void = { text in
                    last = text
                    self.web.callAsyncJavaScript("window.cabinetSaid?.(id, text)", arguments: ["id": id, "text": text], in: nil, in: .page)
                }
                let r = Ollama.chosen ? try await Ollama.ask(messages, quick: hint["quick"] as? Bool == true, json: hint["json"] as? Bool == true, said: said) : try await Claude.ask(messages, said: said)
                reply(["ok": r], nil)
            } catch {
                let p = error as? Claude.Problem
                let stopped = error is CancellationError || (error as? URLError)?.code == .cancelled
                var e = ["code": stopped ? "cancelled" : p?.code ?? "upstream_error", "message": stopped ? "Stopped." : p?.message ?? (Ollama.chosen ? "Ollama stopped answering. Try again." : "Claude could not be reached. Check your internet connection.")]
                if !last.isEmpty, p?.code != "refused" { e["text"] = last }
                reply(["error": e], nil)
            }
            self.asks[id] = nil
        }
    }

    // MARK: AI settings
    @objc func openSettings() { _ = settings() }
    func settings() -> Bool {
        let ok = AISettings().run()
        nameAI()
        return ok
    }
    /// The pages say "Ask Claude" or "Ask Ollama".
    func nameAI() {
        let js = "window.cabinetAI = \"\(Ollama.chosen ? "Ollama" : "Claude")\"; window.cabinet?.redraw()"
        web.configuration.userContentController.removeAllUserScripts()
        web.configuration.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web.evaluateJavaScript(js)
    }

    // MARK: updates
    func look() { Task { if let r = try? await Updates.latest() { offer(r) } } }
    func offer(_ r: Updates.Release) {
        offered = r
        web.callAsyncJavaScript("window.cabinetUpdate?.(v)", arguments: ["v": r.version], in: nil, in: .page)
    }
    @objc func checkNow() {
        Task {
            do {
                if let r = try await Updates.latest() { offer(r) } else { tell("You have the newest version", "Paper cabinet \(appVersion)") }
            } catch { tell("Could not check for updates", error.localizedDescription) }
        }
    }
    func update(_ reply: @escaping (Any?, String?) -> Void) {
        guard let r = offered, !updating else { return reply(nil, updating ? "The update is already on its way." : "There is no update right now.") }
        updating = true
        Task {
            do {
                try await Updates.install(r)
                reply("done", nil)
                Updates.reopen()
                NSApp.terminate(nil)
            } catch { updating = false; reply(nil, error.localizedDescription) }
        }
    }
    func tell(_ title: String, _ text: String) { let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal() }

    // MARK: the window
    func webView(_ w: WKWebView, decidePolicyFor n: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = n.request.url
        if u?.scheme == "cabinet", u?.host == "app" { return decisionHandler(.allow) }
        if n.navigationType == .linkActivated, let u, ["https", "http"].contains(u.scheme) { NSWorkspace.shared.open(u) }
        decisionHandler(.cancel)
    }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for n: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if n.navigationType == .linkActivated, let u = n.request.url, ["https", "http"].contains(u.scheme) { NSWorkspace.shared.open(u) }
        return nil
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        if let r = offered { offer(r) }
        #if LOCALTEST
        test()
        #endif
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }
    func webView(_ w: WKWebView, runOpenPanelWith q: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = q.allowsMultipleSelection
        p.beginSheetModal(for: window) { done($0 == .OK ? p.urls : nil) }
    }
    @objc func bigger() { web.pageZoom = min(2, web.pageZoom + 0.1) }
    @objc func smaller() { web.pageZoom = max(0.6, web.pageZoom - 0.1) }
    @objc func actual() { web.pageZoom = 1 }

    func menus() {
        let bar = NSMenu()
        func menu(_ t: String, _ items: [NSMenuItem]) { let i = NSMenuItem(), m = NSMenu(title: t); items.forEach(m.addItem); i.submenu = m; bar.addItem(i) }
        func item(_ t: String, _ s: Selector?, _ k: String = "", _ to: AnyObject? = nil, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem { let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.target = to; i.keyEquivalentModifierMask = mods; return i }
        menu("Paper cabinet", [item("About Paper cabinet", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), item("Check for Updates…", #selector(checkNow), "", self), .separator(), item("AI Settings…", #selector(openSettings), ",", self), .separator(), item("Hide Paper cabinet", #selector(NSApplication.hide(_:)), "h"), item("Quit Paper cabinet", #selector(NSApplication.terminate(_:)), "q")])
        menu("Edit", [item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", nil, [.command, .shift]), .separator(), item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        menu("View", [item("Bigger Text", #selector(bigger), "+", self), item("Smaller Text", #selector(smaller), "-", self), item("Actual Size", #selector(actual), "0", self)])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = bar
    }

    #if LOCALTEST
    func png(_ im: NSImage?, _ name: String) {
        if let t = im?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: env["CABINET_OUT"]! + "-" + name + ".png")) }
    }
    var tested = false, cover: NSWindow?
    func test() {
        guard !tested, let f = env["CABINET_SCRIPT"], let js = try? String(contentsOfFile: f, encoding: .utf8) else { return }
        tested = true
        if let k = env["CABINET_KEY"] { try? Claude.keep(k) }
        askedForKey = true
        if env["CABINET_COVER"] != nil {
            cover = NSWindow(contentRect: window.frame.insetBy(dx: -20, dy: -20), styleMask: [.borderless], backing: .buffered, defer: false)
            cover!.isReleasedWhenClosed = false; cover!.backgroundColor = .systemGray; cover!.level = .floating; cover!.orderFrontRegardless()
        }
        web.callAsyncJavaScript(js, arguments: ["version": appVersion], in: nil, in: .page) { r in
            var out = ""
            switch r { case .success(let v): out = "\(v)"; case .failure(let e): out = "SCRIPT FAILED: \((e as NSError).userInfo)" }
            try? out.write(toFile: env["CABINET_OUT"]!, atomically: true, encoding: .utf8)
            self.web.takeSnapshot(with: nil) { im, _ in
                if let t = im?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: env["CABINET_OUT"]! + ".png")) }
                if env["CABINET_STAY"] == nil { try? Claude.keep(nil); NSApp.terminate(nil) }
            }
        }
    }
    #endif
}

let app = NSApplication.shared, delegate = MainActor.assumeIsolated { App() }
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
