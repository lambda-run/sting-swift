import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender

struct InferenceOptionsTests {
    @Test func preferencesReachProviderWireFormat() throws {
        let request=ModelRequest(messages:[.init(role:.user,content:"hello")],options:.init(effort:.high,speed:.fast))
        let responses=try #require(JSONSerialization.jsonObject(with:ModelRequestBody.encode(request,model:"gpt-6.1-sol",style:.responses)) as? [String:Any])
        #expect((responses["reasoning"] as? [String:String])?["effort"]=="high")
        #expect(responses["service_tier"] as? String == "fast")
        let chat=try #require(JSONSerialization.jsonObject(with:ModelRequestBody.encode(request,model:"custom",style:.openAI)) as? [String:Any])
        #expect(chat["reasoning_effort"] as? String == "high")
        #expect(chat["service_tier"] as? String == "fast")
        #expect(throws:WorkspaceError.self) { try ModelRequestBody.encode(request,model:"claude",style:.anthropic) }
        let defaults=try #require(JSONSerialization.jsonObject(with:ModelRequestBody.encode(ModelRequest(messages:[]),model:"custom",style:.openAI)) as? [String:Any])
        #expect(defaults["reasoning_effort"]==nil && defaults["service_tier"]==nil)
    }
    @Test func catalogMetadataWinsAndUnknownProxiesGetNoInventedControls() throws {
        let custom=ProxyEndpoint(baseURL:"http://localhost:1234/v1",model:"unknown",style:.responses)
        #expect(ModelDescriptor.documented(id:"gpt-6.1-sol",endpoint:custom).efforts.isEmpty)
        let data=Data(#"{"data":[{"id":"custom","supported_reasoning_levels":["low","high"],"supported_service_tiers":["default"]}]}"#.utf8)
        let model=try #require(ModelDescriptor.decodeCatalog(data,endpoint:custom).first)
        #expect(model.efforts==[.low,.high] && model.speeds==[.standard])
        #expect(model.validated(.init(effort:.medium,speed:.fast))==InferenceOptions())
        #expect(model.validated(.init(effort:.high,speed:.standard))==InferenceOptions(effort:.high,speed:.standard))
    }
    @Test func controlsAreDiscreteAndUseThemeRoles() {
        let controls=ModelControls(efforts:[.low,.medium,.high],speeds:[.standard,.fast],options:.init(effort:.high))
        var frame=DisplayList(width:390,height:controls.height)
        controls.draw(width:390,into:&frame)
        #expect(frame.hits.filter{$0.action == .effort}.count==4)
        #expect(frame.hits.filter{$0.action == .speed}.count==3)
        for hit in frame.hits {
            #expect(frame.hit(x:hit.rect.x+hit.rect.width/2,y:hit.rect.y+hit.rect.height/2)?.value==hit.value)
        }
    }
}
