import Foundation
import Testing
import StingProtocol
import StingRender

struct GlassThemeTests {
    @Test func glassIsIndependentOfPaletteAndCornerPreference() {
        var value=Appearance(); value.selectTheme(.gruvbox); value.rounded=false
        value.toggleGlass()
        #expect(value.theme == .gruvbox && value.glass && !value.rounded)
        value.selectTheme(.paper)
        #expect(value.theme == .paper && value.glass)
        value.toggleGlass()
        #expect(value.theme == .paper && !value.glass)
        #expect(!value.blursBackground)
    }
    @Test func oldGlassPaletteMigratesWithoutLosingTranslucency() throws {
        let data=Data(#"{"theme":"glass","previousTheme":"mirage","glass":true,"rounded":false}"#.utf8)
        var value=try JSONDecoder().decode(Appearance.self,from:data)
        value.migrateLegacyGlass()
        #expect(value.theme == .mirage && value.glass && !value.rounded)
        value.glassBlur=true
        let restored=try JSONDecoder().decode(Appearance.self,from:JSONEncoder().encode(value))
        #expect(restored.theme == .mirage && restored.glass && restored.blursBackground)
    }
    @Test(arguments:[ColorTheme.sting,.light,.paper])
    func glassKeepsOpaqueReadableForegroundAndSolidAccessibilityFallback(theme:ColorTheme) {
        var value=Appearance(); value.selectTheme(theme); value.glass=true
        #expect(value.resolve(.text,reduceTransparency:false).a==1)
        #expect(value.resolve(.muted,reduceTransparency:false).a==1)
        #expect(value.resolve(.panel,reduceTransparency:true).a==1)
        #expect(value.resolve(.background,reduceTransparency:true).a==1)
        let background=value.resolve(.background,reduceTransparency:false)
        let panel=value.resolve(.panel,reduceTransparency:false)
        let composite=1-(1-background.a)*(1-panel.a)
        #expect(composite>0.85 && composite<0.88)
        func luminance(_ ink:Ink)->Double {
            func linear(_ v:Double)->Double { v<=0.04045 ? v/12.92:pow((v+0.055)/1.055,2.4) }
            return 0.2126*linear(ink.r)+0.7152*linear(ink.g)+0.0722*linear(ink.b)
        }
        let solid=value.resolve(.panel,reduceTransparency:true)
        func contrast(_ ink:Ink)->Double {
            let a=luminance(solid),b=luminance(value.resolve(ink,reduceTransparency:false))
            return (max(a,b)+0.05)/(min(a,b)+0.05)
        }
        #expect(contrast(.text)>10)
        #expect(contrast(.muted)>4.5)
    }
    @Test func opacityIsAdjustablePersistedAndBoundedWithoutChangingPalette() throws {
        var value=Appearance(); value.glass=true; value.selectTheme(.paper)
        value.adjustGlassOpacity(by:0.05)
        #expect(abs(value.surfaceOpacity-0.83)<0.0001)
        let restored=try JSONDecoder().decode(Appearance.self,from:JSONEncoder().encode(value))
        #expect(restored.surfaceOpacity==value.surfaceOpacity && restored.theme == .paper)
        value.adjustGlassOpacity(by:10); #expect(value.surfaceOpacity==0.95)
        value.adjustGlassOpacity(by:-10); #expect(value.surfaceOpacity==0.25)
        value.glassOpacity = .nan; #expect(value.surfaceOpacity==Appearance.defaultGlassOpacity)
        #expect(value.resolve(.text,reduceTransparency:false).a==1)
        #expect(value.resolve(.panel,reduceTransparency:true).a==1)
        let legacy=try JSONDecoder().decode(Appearance.self,from:Data(#"{"theme":"paper","glass":true,"rounded":true}"#.utf8))
        #expect(legacy.surfaceOpacity==Appearance.defaultGlassOpacity)
    }
    @Test func glassPaneRimsKeepExistingPaneHitGeometry() {
        let node=ResourceNode(id:"workspace",title:"Workspace",content:.workspace)
        var state=CanvasState(); state.glass=true
        let frames=state.panes.frames(in:WorkspaceLayout().workspaceRect(width:1200,height:800))
        let list=WorkspaceLayout().draw(snapshot:WorkspaceSnapshot(nodes:[node]),state:state,width:1200,height:800,frames:frames)
        let borders=list.commands.filter { if case .roundedStroke = $0 { return true }; return false }
        #expect(borders.count == state.panes.leaves.count)
        let hits=list.hits.filter { $0.action == .focusPane }
        #expect(hits.count==state.panes.leaves.count)
        for hit in hits { #expect(hit.rect==frames[hit.value]) }
        #expect(CommandRegistry.catalog.contains { $0.id == .themeGlass })
    }
}
