import Foundation
import PlatformServices

private final class HostWebLoad: PlatformWebLoad {}

private final class HostWebHistoryItem: PlatformWebHistoryItem {
    let number: Int
    init(_ number: Int) { self.number = number }
}

final class HostWebView: PlatformWebView {
    private struct Visit {
        let load: HostWebLoad
        var isCommitted = false
    }

    private let setup: PlatformWebViewSetup
    private var handler: ((PlatformWebEvent) -> Void)?
    private(set) var page: HostWebPage?
    private(set) var url: URL?
    private var shown: URL?
    private var request: (load: HostWebLoad, url: URL)?
    private var visit: Visit?
    private var allowed: URL?
    private var title = ""
    private var items: (back: [HostWebHistoryItem], forward: [HostWebHistoryItem]) = ([], [])
    private var answers: [Int: (Result<Any?, PlatformWebScriptError>) -> Void] = [:]
    private var lastCall = 0
    private var resources: [Int: PlatformObservation?] = [:]

    init(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) { (self.setup, self.handler) = (setup, handler) }

    deinit { page?.close() }

    func open(_ options: [String: Any], pane: HostWebPane?) {
        let page = HostWebPage(options, pane: pane)
        page.handler = { [weak self] in self?.receive($0, $1) }
        self.page = page
    }

    private var isOpen: Bool { handler != nil }
    private func send(_ event: PlatformWebEvent) { handler?(event) }

    var host: PlatformHost? { page?.pane }
    var canFind: Bool { isOpen && page != nil }
    var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) { (items.back, items.forward) }

    func load(_ request: PlatformWebRequest) -> PlatformWebLoad? { load(request.url, prefersCache: request.prefersCache) }
    func loadFile(_ url: URL) { _ = load(url, prefersCache: false) }

    private func load(_ url: URL, prefersCache: Bool) -> PlatformWebLoad? {
        guard isOpen else { return nil }
        let load = HostWebLoad()
        guard let page, url.scheme?.lowercased() != "javascript" else {
            HostMainQueue.async { [weak self] in self?.send(.failed(.other, isCommitted: false)) }
            return load
        }
        request = (load, url)
        move(to: url)
        if isOpen, !page.send("load", ["url": url.absoluteString, "cached": prefersCache]) { HostMainQueue.async { [weak self] in self?.crash() } }
        return load
    }

    func reload() { page?.send("reload") }
    func goBack() { items.back.last.map(go) }
    func goForward() { items.forward.first.map(go) }

    func stopLoading() {
        if request != nil {
            request = nil
            move(to: shown)
        }
        page?.send("stop")
    }

    func go(to item: PlatformWebHistoryItem) {
        guard let item = item as? HostWebHistoryItem, (items.back + items.forward).contains(where: { $0 === item }) else { return }
        page?.send("go", ["item": item.number])
    }

    func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard isOpen, !text.isEmpty else { return completion(false) }
        ask("find", ["text": text, "backwards": backwards]) { completion(((try? $0.get()) ?? nil) as? Bool ?? false) }
    }

    func run(_ script: String, completion: ((Any?) -> Void)?) {
        guard isOpen else { return }
        ask("run", ["script": script]) { completion?((try? $0.get()) ?? nil) }
    }

    func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        guard isOpen else { return completion(.failure(PlatformWebScriptError("The page is closed."))) }
        guard JSONSerialization.isValidJSONObject(arguments) else { return completion(.failure(PlatformWebScriptError("The arguments can't be sent to the page."))) }
        ask("call", ["function": function, "arguments": arguments, "isolated": isolated], completion)
    }

    private func ask(_ action: String, _ values: [String: Any], _ answer: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        lastCall += 1
        answers[lastCall] = answer
        if page?.send(action, values.merging(["call": lastCall]) { $1 }) != true { answers.removeValue(forKey: lastCall)?(.failure(PlatformWebScriptError("The page didn't answer."))) }
    }

    func setBackground(_ color: PlatformColor) {
        let parts = color.components.map(Double.init)
        page?.send("background", ["color": parts.count < 4 ? Array(repeating: parts.first ?? 0, count: 3) + [parts.last ?? 1] : Array(parts.prefix(4))])
    }

    func close() {
        guard isOpen else { return }
        handler = nil
        (url, shown, request, visit) = (nil, nil, nil, nil)
        items = ([], [])
        let loads = resources.values
        resources = [:]
        for case let load? in loads { load.cancel() }
        let page = page
        self.page = nil
        page?.close()
        let waiting = answers.values
        answers = [:]
        for answer in waiting { answer(.failure(PlatformWebScriptError("The page is closed."))) }
    }

    private func move(to address: URL?) {
        guard isOpen, url != address else { return }
        url = address
        if let address { send(.address(address)) }
    }

    private func change(title text: String) {
        guard text != title else { return }
        title = text
        send(.title(text))
    }

    private func matches(_ url: URL, _ address: String) -> Bool {
        let text = url.absoluteString
        return text == address || text + "/" == address || URL(string: address) == url
    }

    private func receive(_ event: String, _ values: [String: Any]) {
        guard isOpen else { return }
        let text = values["text"] as? String ?? "", address = values["url"] as? String ?? ""
        switch event {
        case "address": show(address)
        case "decide": decide(address, values)
        case "started":
            if request == nil { move(to: allowed ?? url) }
            visit = Visit(load: request?.load ?? HostWebLoad())
            request = nil
            send(.started)
        case "redirected": send(.redirected(visit?.load))
        case "committed":
            visit?.isCommitted = true
            shown = url
            change(title: "")
            send(.committed(visit?.load))
            send(.resized)
        case "finished":
            visit = nil
            send(.finished)
        case "failed": fail(values)
        case "crashed": crash()
        case "title": change(title: text)
        case "progress": (values["value"] as? Double).map { send(.progress($0)) }
        case "history": change(history: values)
        case "message": send(.message(PlatformWebMessage(body: values["body"], isMainFrame: values["main"] as? Bool ?? false, origin: origin(values["origin"] as? String))))
        case "window": URL(string: address).map { send(.newWindow($0)) }
        case "closed": send(.closed)
        case "resized": send(.resized)
        case "answer": answer(values)
        case "alert": send(.alert(text, reply(values, fallback: ()) { _ in true }))
        case "confirm": send(.confirm(text, reply(values, fallback: false) { $0 }))
        case "files": send(.chooseFiles(multiple: values["multiple"] as? Bool ?? false, folders: false, reply(values, fallback: nil) { $0?.map(\.absoluteString) ?? [] }))
        case "capture": send(.capture((values["kind"] as? Int).flatMap(PlatformWebCapture.init) ?? .cameraAndMicrophone, reply(values, fallback: .ask) { $0 == .allow }))
        case "resource": serve(address, values)
        default: break
        }
    }

    private func reply<Answer>(_ values: [String: Any], fallback: Answer, _ value: @escaping (Answer) -> Any) -> PlatformReply<Answer> {
        let question = values["question"] as? Int ?? 0
        return PlatformReply(fallback: fallback) { [weak page] in page?.send("answer", ["question": question, "value": value($0)]) }
    }

    private func decide(_ address: String, _ values: [String: Any]) {
        let isWindow = values["window"] as? Bool ?? false, target = URL(string: address)
        if values["redirect"] as? Bool == true, visit?.isCommitted == false { move(to: target) }
        let request = PlatformWebNavigationRequest(url: target, isLink: values["link"] as? Bool ?? false, isFromMainFrame: true, target: isWindow ? .newWindow : .mainFrame)
        let answer = reply(values, fallback: false) { (isAllowed: Bool) in isAllowed }
        send(.decide(request, PlatformReply(fallback: false) { [weak self] isAllowed in
            if !isAllowed { self?.refuse(address) } else if !isWindow { self?.allowed = target }
            answer(isAllowed)
        }))
    }

    private func refuse(_ address: String) {
        guard let refused = request, matches(refused.url, address) else { return }
        request = nil
        move(to: shown)
    }

    private func show(_ address: String) {
        guard !address.isEmpty, let target = URL(string: address) else { return }
        if let request, !matches(request.url, address) { return }
        if request == nil, visit?.isCommitted != false { shown = target }
        move(to: target)
    }

    private func fail(_ values: [String: Any]) {
        let reasons: [String: PlatformWebLoadError] = ["cancelled": .cancelled, "interrupted": .interrupted, "hostNotFound": .hostNotFound, "fileNotFound": .fileNotFound]
        let isCommitted = values["committed"] as? Bool ?? false
        visit = nil
        if !isCommitted, request == nil { move(to: shown) }
        send(.failed(reasons[values["reason"] as? String ?? ""] ?? .other, isCommitted: isCommitted))
    }

    private func crash() {
        guard isOpen else { return }
        let isCommitted = request == nil && visit?.isCommitted ?? true
        (request, visit) = (nil, nil)
        if !isCommitted { move(to: shown) }
        let waiting = answers.values
        answers = [:]
        for answer in waiting { answer(.failure(PlatformWebScriptError("The page didn't answer."))) }
        send(.failed(.other, isCommitted: isCommitted))
    }

    private func change(history values: [String: Any]) {
        let known = Dictionary((items.back + items.forward).map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        func list(_ name: String) -> [HostWebHistoryItem] { (values[name] as? [Int] ?? []).map { known[$0] ?? HostWebHistoryItem($0) } }
        let couldGoBack = !items.back.isEmpty
        items = (list("back"), list("forward"))
        if items.back.isEmpty == couldGoBack { send(.canGoBack(!couldGoBack)) }
    }

    private func answer(_ values: [String: Any]) {
        guard let call = values["call"] as? Int, let answer = answers.removeValue(forKey: call) else { return }
        if let error = values["error"] as? String { return answer(.failure(PlatformWebScriptError(error))) }
        answer(.success(values["value"].flatMap { $0 is NSNull ? nil : $0 }))
    }

    private func origin(_ address: String?) -> PlatformWebOrigin? {
        address.flatMap(URLComponents.init(string:)).flatMap { PlatformWebOrigin(scheme: $0.scheme ?? "", host: $0.host ?? "", port: $0.port) }
    }

    private func serve(_ address: String, _ values: [String: Any]) {
        let question = values["question"] as? Int ?? 0
        let answer = reply(values, fallback: PlatformWebResponse?.none) { response in
            response.map { ["status": $0.status, "headers": $0.headers, "body": $0.body.base64EncodedString()] as [String: Any] } ?? [:]
        }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), let loader = setup.loaders.first(where: { $0.key.lowercased() == scheme })?.value else { return answer(nil) }
        resources[question] = .some(nil)
        let observation = loader(url, PlatformReply(fallback: .failure(CancellationError())) { [weak self] result in
            self?.resources.removeValue(forKey: question)
            answer(try? result.get())
        })
        if resources[question] != nil { resources[question] = observation }
    }
}
