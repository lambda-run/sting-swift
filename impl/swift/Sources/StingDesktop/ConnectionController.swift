import AppKit
import StingProviders
import StingRender

@MainActor
final class ConnectionController:SurfaceWindowController {
    private let store:WorkspaceStore
    private let endpointField=NSTextField(string:"http://127.0.0.1:8317/v1")
    private let keyField=NSSecureTextField()
    private let modelField=NSTextField()
    private var connection="ChatGPT"
    private var style=ProxyStyle.openAI
    private var models:[String]=[]
    private var popup:String?
    private var status="Choose browser sign-in, or connect an existing proxy below."
    private var usePlan=false
    private var busy=false
    private var task:Task<Void,Never>?
    init(store:WorkspaceStore) throws {
        self.store=store
        try super.init(title:"Connections",width:600,height:580)
        textInput(endpointField)
        textInput(keyField,placeholder:"API or proxy key, if required")
        textInput(modelField,placeholder:"Choose or enter a model ID")
        didClose={ [weak self] in self?.task?.cancel() }
        if store.chatGPTEmail != nil {
            usePlan=true; connection="ChatGPT"; modelField.stringValue=store.connectedModel
            endpointField.stringValue="https://api.openai.com/v1"
            status="ChatGPT sign-in is saved. Load models or choose a model to continue."
        }
    }
    required init?(coder:NSCoder) { fatalError() }
    private var endpoint:ProxyEndpoint { ProxyEndpoint(baseURL:endpointField.stringValue,model:modelField.stringValue,style:style,apiKey:keyField.stringValue) }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        endpointField.isHidden=popup != nil; keyField.isHidden=popup != nil; modelField.isHidden=popup != nil
        button(&list,Rect(24,64,263,36),busy ? "Connecting…":(store.chatGPTEmail == nil ? "Continue with ChatGPT":"Reconnect ChatGPT"),"signin",primary:true,enabled:!busy)
        button(&list,Rect(303,64,width-327,36),"Claude Console ↗","claude")
        list.text("Existing proxy / API",24,125,width-48,size:11,ink:.muted)
        let rows=[("Connection",connection),("Protocol",style == .anthropic ? "Anthropic Messages":(style == .responses ? "OpenAI Responses":"OpenAI Chat Completions")),("Base URL",""),("Key",""),("Model","")]
        for (i,row) in rows.enumerated() {
            let y=153+Double(i)*52
            list.text(row.0,24,y+11,112,size:12,ink:.muted)
            let rect=Rect(146,y,width-170,35); list.fill(rect,.raised)
            if i<2 {
                list.text(row.1,158,y+10,rect.width-42,size:12)
                list.commands.append(.icon(Rect(width-45,y+13,10,10),"chevronDown",.muted))
                list.hits.append(HitRegion(rect,i==0 ? "connection":"protocol"))
            }
        }
        endpointField.frame=NSRect(x:158,y:267,width:width-195,height:22)
        keyField.frame=NSRect(x:158,y:319,width:width-195,height:22)
        modelField.frame=NSRect(x:158,y:371,width:width-230,height:22)
        list.commands.append(.icon(Rect(width-45,374,10,10),"chevronDown",.muted))
        list.hits.append(HitRegion(Rect(width-62,361,38,35),"models"))
        button(&list,Rect(146,421,135,35),"Load models","load")
        button(&list,Rect(width-182,421,158,35),"Use connection","use",primary:true)
        MarkdownRenderer().draw(markdown:status,in:Rect(10,474,width-20,88),into:&list)
        if let popup {
            let choices=popup=="connection" ? ["ChatGPT","Claude","OpenRouter","Custom"]:popup=="protocol" ? ["OpenAI Chat Completions","OpenAI Responses","Anthropic Messages"]:Array(models.prefix(6))
            let y=popup=="connection" ? 188.0:popup=="protocol" ? 240.0:396.0
            let startY=min(y,height-Double(choices.count)*29-12)
            list.fill(Rect(146,startY,width-170,Double(choices.count)*29),.panel)
            for (i,value) in choices.enumerated() {
                let row=Rect(146,startY+Double(i)*29,width-170,29)
                list.text(value,158,row.y+7,row.width-20,size:12)
                list.hits.append(HitRegion(row,"choose",popup+"|"+value))
            }
        }
    }
    override func handle(_ hit:HitRegion) {
        guard !busy else { return }
        switch hit.action {
        case "signin": signIn()
        case "claude":
            usePlan=false; connection="Claude"; style = .anthropic
            endpointField.stringValue="https://api.anthropic.com/v1"
            status="Sign in to Claude Console, create an API key, then paste it here."
            NSWorkspace.shared.open(URL(string:"https://console.anthropic.com/settings/keys")!)
        case "connection","protocol","models": popup=popup==hit.action ? nil:hit.action
        case "choose":
            let values=hit.value.split(separator:"|",maxSplits:1).map(String.init)
            if values.count==2 {
                if values[0]=="connection" {
                    connection=values[1]; usePlan=false; models=[]; modelField.stringValue=""; keyField.stringValue=""
                    if connection=="OpenRouter" { style = .openAI; endpointField.stringValue="https://openrouter.ai/api/v1" }
                    else if connection=="Claude" { style = .anthropic; endpointField.stringValue="https://api.anthropic.com/v1" }
                    else if connection=="ChatGPT" { style = .openAI; endpointField.stringValue="https://api.openai.com/v1" }
                    status=connection=="OpenRouter" ? "Enter your OpenRouter key, load models, then choose a model. Tool support depends on the selected model.":"Enter an endpoint, credentials and model."
                }
                else if values[0]=="protocol" { style=values[1]=="Anthropic Messages" ? .anthropic:(values[1]=="OpenAI Responses" ? .responses:.openAI) }
                else { modelField.stringValue=values[1] }
            }
            popup=nil
        case "load": loadModels()
        case "use": connect()
        default: popup=nil
        }
        invalidate()
    }
    private func setStatus(_ value:String) { status=value; invalidate() }
    private func signIn() {
        guard !busy else { return }
        popup=nil; busy=true; setStatus("Starting secure browser sign-in…")
        task=Task { [weak self] in
            guard let self else { return }
            defer { busy=false; invalidate() }
            do {
                models=try await store.signInChatGPT { [weak self] message in await self?.setStatus(message) }
                modelField.stringValue=models.first(where:{$0==store.connectedModel}) ?? models.first ?? ""
                usePlan=true; connection="ChatGPT"; endpointField.stringValue="https://api.openai.com/v1"
                guard !modelField.stringValue.isEmpty else { setStatus("Sign-in saved. No models were returned. Retry Load models."); return }
                try await store.useChatGPT(model:modelField.stringValue)
                close(); NSApp.activate(ignoringOtherApps:true)
            } catch {
                if store.chatGPTEmail != nil {
                    usePlan=true; connection="ChatGPT"; endpointField.stringValue="https://api.openai.com/v1"
                    setStatus("Sign-in is saved. \(error.localizedDescription) Retry Load models; you do not need to sign in again.")
                } else { setStatus(error.localizedDescription) }
            }
        }
    }
    private func loadModels() {
        setStatus("Loading models…")
        Task { [weak self] in
            guard let self else { return }
            do { models=try await (usePlan ? store.chatGPT.models():ProxyModelProvider(endpoint:endpoint).models()); modelField.stringValue=models.first ?? ""; setStatus("\(models.count) models available.") }
            catch { setStatus(error.localizedDescription) }
        }
    }
    private func connect() {
        guard !modelField.stringValue.isEmpty else { setStatus("Choose or enter a model first."); return }
        Task { [weak self] in
            guard let self else { return }
            do {
                if usePlan { try await store.useChatGPT(model:modelField.stringValue) }
                else { try await store.connectProxy(name:connection,endpoint:endpoint) }
                keyField.stringValue=""; close()
            } catch { setStatus(error.localizedDescription) }
        }
    }
}
