import Foundation
import CryptoKit
import Security
import StingProtocol

public actor ChatGPTAccount: ModelProvider {
    private struct Credential:Codable,Sendable {
        var clientID:String
        var subject:String
        var email:String
        var accessToken:String
        var refreshToken:String?
        var idToken:String
        var expires:Date
        var scopes:[String]
    }
    private var credential:Credential?
    private var refreshTask:Task<Credential,Error>?
    private var selectedModel=""
    private var signingIn=false
    public init() {
        credential=try? Self.readCredential()
        selectedModel=UserDefaults.standard.string(forKey:"Sting.ChatGPT.model") ?? ""
    }
    public func connectedEmail()->String? { credential?.email }
    public func model()->String { selectedModel }
    public func selectModel(_ value:String) { selectedModel=value }
    public func inferenceSession(model:String) async throws -> ChatGPTSession {
        guard !model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw WorkspaceError.invalid("Choose a ChatGPT model first") }
        let token=try await accessToken()
        guard let credential else { throw WorkspaceError.invalid("Sign in to ChatGPT first") }
        return ChatGPTSession(accessToken:token,model:model,expiresAt:credential.expires)
    }
    public func models() async throws -> [String] { try await catalog().map(\.id) }
    public func catalog() async throws -> [ModelDescriptor] {
        let token=try await accessToken()
        return try await ProxyModelProvider(endpoint:ProxyEndpoint(baseURL:"https://api.openai.com/v1",model:"",style:.responses,apiKey:token)).catalog()
    }
    public func signIn(openBrowser:@escaping @Sendable (URL) async throws -> Void,
                       progress:@escaping @Sendable (String) async -> Void = { _ in }) async throws -> String {
        guard !signingIn else { throw WorkspaceError.invalid("A ChatGPT sign-in is already in progress") }
        signingIn=true; defer { signingIn=false }
        let defaults=UserDefaults.standard
        let host=defaults.string(forKey:"Sting.ChatGPT.host") ?? "urn:uuid:"+UUID().uuidString.lowercased()
        defaults.set(host,forKey:"Sting.ChatGPT.host")
        let state=try Self.random(),nonce=try Self.random(),verifier=try Self.random()
        let callback=OAuthLoopback(state:state)
        await progress("Preparing the local sign-in callback…")
        let redirect=try await callback.start()
        let timeout=Task { try? await Task.sleep(for:.seconds(300)); if !Task.isCancelled { await callback.cancel() } }
        defer { timeout.cancel(); Task { await callback.cancel() } }
        let savedClient=credential?.clientID ?? defaults.string(forKey:"Sting.ChatGPT.client")
        var items=[
            URLQueryItem(name:"client_id",value:savedClient ?? "dynamic_agent_client"),
            URLQueryItem(name:"ext_agent_host_id",value:host),
            URLQueryItem(name:"response_type",value:"code"),
            URLQueryItem(name:"redirect_uri",value:redirect.absoluteString),
            URLQueryItem(name:"scope",value:"openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"),
            URLQueryItem(name:"resource",value:"https://api.openai.com/v1"),
            URLQueryItem(name:"state",value:state),URLQueryItem(name:"nonce",value:nonce),
            URLQueryItem(name:"code_challenge_method",value:"S256"),
            URLQueryItem(name:"code_challenge",value:Self.base64(Data(SHA256.hash(data:Data(verifier.utf8)))))
        ]
        if savedClient==nil { items.append(URLQueryItem(name:"agent_name_hint",value:"Sting")) }
        if let credential { items.append(URLQueryItem(name:"id_token_hint",value:credential.idToken)) }
        var url=URLComponents(string:"https://auth.openai.com/api/accounts/authorize")!; url.queryItems=items
        await progress("Opening ChatGPT in your browser…")
        try await openBrowser(url.url!)
        await progress("Waiting for your browser approval. You can close this window to cancel.")
        let result=try await withTaskCancellationHandler {
            try await callback.wait()
        } onCancel: { Task { await callback.cancel() } }
        if result["error"] != nil { throw WorkspaceError.invalid("ChatGPT sign-in was not approved") }
        await progress("Verifying the ChatGPT connection…")
        guard let code=result["code"],let client=result["client_id"] ?? savedClient,client != "dynamic_agent_client",
              savedClient==nil || client==savedClient else { throw WorkspaceError.invalid("ChatGPT returned an incomplete registration") }
        defaults.set(client,forKey:"Sting.ChatGPT.client")
        let tokens=try await Self.tokenRequest(["grant_type":"authorization_code","client_id":client,"code":code,"code_verifier":verifier,"redirect_uri":redirect.absoluteString,"resource":"https://api.openai.com/v1"])
        guard let id=tokens["id_token"] as? String,let access=tokens["access_token"] as? String else { throw WorkspaceError.invalid("ChatGPT did not return sign-in tokens") }
        let identity=try await Self.verifyIDToken(id,client:client,nonce:nonce)
        if let old=credential,old.clientID==client,old.subject != identity.subject { throw WorkspaceError.invalid("The returned account does not match this registration") }
        let scopes=(tokens["scope"] as? String ?? "").split(separator:" ").map(String.init)
        guard scopes.contains("chatgpt.tokens.use.direct") else { throw WorkspaceError.invalid("Sign-in succeeded, but ChatGPT plan usage was not enabled. Reconnect and allow plan usage.") }
        let value=Credential(clientID:client,subject:identity.subject,email:identity.email,accessToken:access,refreshToken:tokens["refresh_token"] as? String,idToken:id,expires:Date().addingTimeInterval(tokens["expires_in"] as? Double ?? 3600),scopes:scopes)
        try Self.save(value); credential=value; return value.email
    }
    private func accessToken() async throws -> String {
        guard let saved=credential else { throw WorkspaceError.invalid("Continue with ChatGPT in Connections first") }
        if saved.expires.timeIntervalSinceNow>60 { return saved.accessToken }
        if let refreshTask { return try await refreshTask.value.accessToken }
        let task=Task<Credential,Error> {
            guard let refresh=saved.refreshToken else { throw WorkspaceError.invalid("Please sign in to ChatGPT again") }
            let tokens=try await Self.tokenRequest(["grant_type":"refresh_token","client_id":saved.clientID,"refresh_token":refresh,"resource":"https://api.openai.com/v1"])
            guard let access=tokens["access_token"] as? String else { throw WorkspaceError.invalid("Please reconnect ChatGPT") }
            var next=saved; next.accessToken=access
            next.refreshToken=tokens["refresh_token"] as? String ?? refresh
            next.expires=Date().addingTimeInterval(tokens["expires_in"] as? Double ?? 3600)
            try Self.save(next); return next
        }
        refreshTask=task
        do { let value=try await task.value; credential=value; refreshTask=nil; return value.accessToken }
        catch { refreshTask=nil; throw error }
    }
    public nonisolated var supportsTools:Bool { true }
    public nonisolated func stream(_ messages:[ChatTurn])->AsyncThrowingStream<ModelEvent,Error> { stream(ModelRequest(messages:messages)) }
    public nonisolated func stream(_ request:ModelRequest)->AsyncThrowingStream<ModelEvent,Error> {
        AsyncThrowingStream { continuation in
            let task=Task {
                do {
                    let token=try await accessToken(),model=await selectedModel
                    let provider=ProxyModelProvider(endpoint:ProxyEndpoint(baseURL:"https://api.openai.com/v1",model:model,style:.responses,apiKey:token))
                    for try await event in provider.stream(request) { continuation.yield(event) }
                    continuation.finish()
                } catch { continuation.finish(throwing:error) }
            }
            continuation.onTermination={ @Sendable _ in task.cancel() }
        }
    }
    private static func tokenRequest(_ fields:[String:String]) async throws -> [String:Any] {
        var request=URLRequest(url:URL(string:"https://auth.openai.com/api/accounts/oauth/token")!)
        request.httpMethod="POST"; request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        var components=URLComponents(); components.queryItems=fields.map { URLQueryItem(name:$0.key,value:$0.value) }
        request.httpBody=components.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B").data(using:.utf8)
        let (data,response)=try await URLSession.shared.data(for:request)
        guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode),let json=try JSONSerialization.jsonObject(with:data) as? [String:Any] else {
            throw WorkspaceError.invalid("ChatGPT token exchange failed. Please retry sign-in.")
        }
        return json
    }
    private static func verifyIDToken(_ token:String,client:String,nonce:String) async throws -> (subject:String,email:String) {
        let parts=token.split(separator:".").map(String.init)
        guard parts.count==3,let headerData=decode(parts[0]),let payloadData=decode(parts[1]),let signature=decode(parts[2]),
              let header=try JSONSerialization.jsonObject(with:headerData) as? [String:Any],header["alg"] as? String == "RS256",
              let kid=header["kid"] as? String,let claims=try JSONSerialization.jsonObject(with:payloadData) as? [String:Any] else { throw WorkspaceError.invalid("Invalid ChatGPT identity token") }
        let (metadataData,_)=try await URLSession.shared.data(from:URL(string:"https://auth.openai.com/.well-known/openid-configuration")!)
        guard let metadata=try JSONSerialization.jsonObject(with:metadataData) as? [String:Any],
              let jwks=metadata["jwks_uri"] as? String,let url=URL(string:jwks),url.scheme=="https",url.host=="auth.openai.com" else { throw WorkspaceError.invalid("Invalid identity signing-key location") }
        let (keysData,_)=try await URLSession.shared.data(from:url)
        guard let keys=try JSONSerialization.jsonObject(with:keysData) as? [String:Any],let list=keys["keys"] as? [[String:Any]],
              let key=list.first(where:{$0["kid"] as? String == kid && $0["kty"] as? String == "RSA"}),
              let n=key["n"] as? String,let e=key["e"] as? String,let modulus=decode(n),let exponent=decode(e) else { throw WorkspaceError.invalid("ChatGPT signing key was not found") }
        let der=asn1(0x30,asn1Integer(modulus)+asn1Integer(exponent))
        let attrs=[kSecAttrKeyType:kSecAttrKeyTypeRSA,kSecAttrKeyClass:kSecAttrKeyClassPublic] as CFDictionary
        guard let publicKey=SecKeyCreateWithData(der as CFData,attrs,nil),
              SecKeyVerifySignature(publicKey,.rsaSignatureMessagePKCS1v15SHA256,Data((parts[0]+"."+parts[1]).utf8) as CFData,signature as CFData,nil) else { throw WorkspaceError.invalid("ChatGPT identity signature did not verify") }
        let audiences=(claims["aud"] as? [String]) ?? [claims["aud"] as? String ?? ""]
        guard claims["iss"] as? String == "https://auth.openai.com",audiences.contains(client),claims["nonce"] as? String == nonce,
              let expires=claims["exp"] as? Double,expires>Date().timeIntervalSince1970,
              let subject=claims["sub"] as? String else { throw WorkspaceError.invalid("ChatGPT identity claims did not verify") }
        return (subject,claims["email"] as? String ?? "ChatGPT account")
    }
    private static func asn1Integer(_ data:Data)->Data { asn1(0x02,(data.first ?? 0)>127 ? Data([0])+data:data) }
    private static func asn1(_ tag:UInt8,_ data:Data)->Data {
        var length:[UInt8]=[]; var n=data.count
        if n<128 { length=[UInt8(n)] } else { while n>0 { length.insert(UInt8(n&255),at:0); n >>= 8 }; length.insert(0x80|UInt8(length.count),at:0) }
        return Data([tag]+length)+data
    }
    private static func base64(_ data:Data)->String { data.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"") }
    private static func decode(_ text:String)->Data? { let value=text.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/"); return Data(base64Encoded:value+String(repeating:"=",count:(4-value.count%4)%4)) }
    private static func random() throws -> String {
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)==errSecSuccess else { throw WorkspaceError.invalid("Could not generate sign-in challenge") }
        return base64(Data(bytes))
    }
    private static var query:[String:Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"run.lambda.sting.chatgpt",kSecAttrAccount as String:"active"] }
    private static func readCredential() throws -> Credential? {
        var query=query; query[kSecReturnData as String]=true
        var value:CFTypeRef?
        let status=SecItemCopyMatching(query as CFDictionary,&value)
        if status==errSecItemNotFound { return nil }
        guard status==errSecSuccess,let data=value as? Data else { throw WorkspaceError.invalid("Could not read ChatGPT connection from Keychain") }
        return try JSONDecoder().decode(Credential.self,from:data)
    }
    private static func save(_ value:Credential) throws {
        let data=try JSONEncoder().encode(value)
        var status=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status==errSecItemNotFound { var item=query; item[kSecValueData as String]=data; item[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly; status=SecItemAdd(item as CFDictionary,nil) }
        guard status==errSecSuccess else { throw WorkspaceError.invalid("Could not save the ChatGPT connection in Keychain") }
    }
}
