import Foundation
import Testing
import StingProtocol
@testable import OneShotUI
@testable import StingRender

struct MathRenderingTests {
    @Test func diagonalProofRendersVerticalDotsAndSeparatedCasesBrace() throws {
        let aligned = #"""
            \begin{aligned}
            x_1 &= 0.d_{11}d_{12}d_{13}d_{14}\ldots\\
            x_2 &= 0.d_{21}d_{22}d_{23}d_{24}\ldots\\
            x_3 &= 0.d_{31}d_{32}d_{33}d_{34}\ldots\\
            &\ \vdots
            \end{aligned}
            """#
        let source = "\\[\n" + aligned + "\n\\]"
        let layout = MarkdownLayout(source, width: 700)
        #expect(layout.formulas.count == 1 && layout.codeBlocks.isEmpty)
        let math = MathTypesetting(aligned)
        #expect(math.supported && math.box.glyphs.contains { $0.text == "⋮" })
        let cases = MathTypesetting(
            #"b_n=\begin{cases}2,&\text{if }d_{nn}=1,\\1,&\text{otherwise.}\end{cases}"#)
        #expect(cases.supported)
        let brace = try #require(cases.box.glyphs.first { $0.text == "{" })
        let firstNumber = try #require(cases.box.glyphs.first { $0.text == "2" })
        let braceWidth = MathTypesetting("{", size: brace.size).width
        #expect(firstNumber.x > brace.x + braceWidth)
        #expect(firstNumber.y < brace.y)
        #expect(
            cases.box.glyphs.first { $0.text == "1" && $0.x == firstNumber.x }?.y ?? 0
                > firstNumber.y)
        #expect(MathTypesetting(#"\begin{bmatrix}1&\cdots\\\vdots&\ddots\end{bmatrix}"#).supported)
    }
    @Test func boxedEquationsRenderAndKeepCompactCopyControls() throws {
        let expressions = [
            #"\boxed{1^3+2^3+\cdots+n^3=\left(1+2+\cdots+n\right)^2=\left(\frac{n(n+1)}2\right)^2}"#,
            #"\boxed{\sum_{n=1}^{\infty}\frac{1}{n^2}=\frac{\pi^2}{6}}"#,
        ]
        for expression in expressions {
            let math = MathTypesetting(expression)
            #expect(math.supported)
            #expect(math.box.rules.filter { $0.height > 0 }.count == 2)
            #expect(math.box.glyphs.allSatisfy { $0.x > 0 && $0.x < math.width })
            let source = "\\[\n" + expression + "\n\\]"
            for width in [220.0, 900] {
                let layout = MarkdownLayout(source, width: width)
                #expect(layout.formulas.count == 1 && layout.codeBlocks.isEmpty)
                var list = DisplayList(width: width, height: 600)
                MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, width, 600), into: &list)
                let copy = try #require(
                    list.hits.first { $0.accessibility.label == "Copy equation as LaTeX" })
                #expect(copy.value == source && copy.rect.width == 30)
                #expect(
                    list.commands.contains {
                        if case .rotatedIcon(_, let icon, _, _) = $0 { return icon == .copy }
                        return false
                    })
            }
        }
        #expect(!MathTypesetting(#"\boxed{\unsupported{x}}"#).supported)
    }
    @Test func fractionsScriptsRootsAndMatricesHaveMeasuredGeometry() {
        for source in [
            #"\frac{-b \pm \sqrt{b^2-4ac}}{2a}"#, #"\sum_{i=1}^{n} x_i^2"#,
            #"\int_0^\infty e^{-x} dx"#, #"\begin{aligned}a &= b+c\\d &= \frac{1}{2}\end{aligned}"#,
            #"\begin{bmatrix}a & b\\c & d\end{bmatrix}"#,
        ] {
            let math = MathTypesetting(source)
            #expect(math.supported)
            #expect(math.width.isFinite && math.width > 0)
            #expect(math.height.isFinite && math.height > 18)
            #expect(math.box.glyphs.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.size > 0 })
        }
        let fraction = MathTypesetting(#"\frac{a}{b}"#)
        #expect(fraction.box.rules.count == 1)
        let a = fraction.box.glyphs.first { $0.text == "a" },
            b = fraction.box.glyphs.first { $0.text == "b" }
        #expect((a?.y ?? 0) < (b?.y ?? 0))
    }
    @Test func chatMathKeepsSurroundingTextAndCopyableSource() throws {
        let source =
            #"Energy is $E=mc^2$ and the root is \( \sqrt{x} \)."# + "\n\n"
            + #"\[\frac{1}{1+x^2}\]"#
        let layout = MarkdownLayout(source, width: 330)
        #expect(layout.formulas.count == 3)
        #expect(layout.text.contains("Energy is $E=mc^2$"))
        #expect(layout.text.contains(#"\[\frac{1}{1+x^2}\]"#))
        let plain = layout.rows.map(\.text).joined()
        #expect(plain.contains("Energy is") && plain.contains("and the root is"))
        var list = DisplayList(width: 330, height: 600)
        MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, 330, 600), into: &list)
        let copy = try #require(
            list.hits.first { $0.accessibility.label == "Copy equation as LaTeX" })
        #expect(copy.value == #"\[\frac{1}{1+x^2}\]"#)
        let document = try #require(list.textDocuments.first)
        #expect(document.lines.map(\.start) == document.lines.map(\.start).sorted())
        #expect(
            layout.height >= layout.formulas.map { $0.y + $0.layout.height * $0.scale }.max() ?? 0)
    }
    @Test func codeCurrencyEscapesAndUnknownSyntaxRemainFaithful() {
        for source in [
            #"Price: $5 and $10."#, #"Price range: $3.50–$5.00."#, #"`$x^2$` is code"#,
            #"Escaped \$x\$"#,
        ] {
            #expect(MarkdownLayout(source, width: 400).formulas.isEmpty)
        }
        #expect(MarkdownLayout("```tex\n$E=mc^2$\n```", width: 400).formulas.isEmpty)
        let unsupported = #"\[\unsupported{a}\]"#
        let fallback = MarkdownLayout(unsupported, width: 180)
        #expect(fallback.formulas.isEmpty)
        #expect(fallback.codeBlocks.first?.text == unsupported)
        #expect(
            !MathTypesetting(
                String(repeating: "{", count: 100) + "x" + String(repeating: "}", count: 100)
            ).supported)
        #expect(!MathTypesetting(String(repeating: "x", count: 5000)).supported)
        #expect(!MathTypesetting(#"\frac{1}{"#).supported)
    }
    @Test func narrowInlineFractionsWrapWithoutOverlappingTheNextLine() {
        let layout = MarkdownLayout(
            #"Before $\frac{x^2+1}{\sqrt{y}}$ after this formula with a long sentence."#
                + "\nFollowing paragraph.", width: 180)
        #expect(layout.formulas.count == 1)
        let formula = layout.formulas[0]
        #expect(formula.x + formula.layout.width * formula.scale <= 162.01)
        let next = layout.rows.first { $0.text.contains("Following") }
        if let next { #expect(next.y + 1 >= formula.y + formula.layout.height * formula.scale) }
    }
}

struct MathRegressionTests {
    @Test(arguments: [#"\binom{23}{2}"#, #"\dbinom{n}{k}"#, #"\tbinom{n+1}{2}"#])
    func binomialHasStackedArgumentsWithoutAFractionBar(_ source: String) {
        let math = MathTypesetting(source)
        #expect(math.supported)
        #expect(math.box.rules.isEmpty)
        #expect(math.box.glyphs.contains { $0.text == "(" })
        #expect(math.box.glyphs.contains { $0.text == ")" })
        let digits = math.box.glyphs.filter { $0.text == "2" }
        if source.contains("23") { #expect(Set(digits.map(\.y)).count == 2) }
    }
    @Test(arguments: [180.0, 320, 1000])
    func screenshotEquationRendersAndCopiesExactly(_ width: Double) throws {
        let equation = #"\[\binom{23}{2}=\frac{23\cdot22}{2}=\boxed{253}\]"#
        let source =
            "Why so high? With 23 people, there are\n\n" + equation
            + "\n\npairs that could match—not just 23 chances."
        let layout = MarkdownLayout(source, width: width)
        #expect(layout.formulas.count == 1)
        #expect(layout.codeBlocks.isEmpty)
        let formula = try #require(layout.formulas.first)
        #expect(formula.x >= 0 && formula.x + formula.layout.width * formula.scale <= width)
        #expect(layout.rows.contains { $0.text.contains("pairs") })
        var frame = DisplayList(width: width, height: 700)
        MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, width, 700), into: &frame)
        #expect(
            frame.hits.contains {
                $0.accessibility.label == "Copy equation as LaTeX" && $0.value == equation
            })
    }
    @Test(arguments: [#"\(x^2\)"#, "$x^2$", #"\[x^2\]"#, "$$x^2$$", "$$\nx^2\n$$", "\\[\nx^2\n\\]"])
    func delimiterVariantsProduceOneFormula(_ source: String) {
        let layout = MarkdownLayout(source, width: 320)
        #expect(layout.formulas.count == 1)
        #expect(layout.codeBlocks.isEmpty)
        #expect(layout.text.contains(source))
    }
    @Test(arguments: [#"\frac{1}"#, #"x^2^3"#, #"x_1_2"#, #"\begin{matrix}a\end{cases}"#])
    func malformedMathFallsBackWithoutLosingSource(_ expression: String) {
        #expect(!MathTypesetting(expression).supported)
        let source = "\\[" + expression + "\\]"
        let layout = MarkdownLayout(source, width: 260)
        #expect(layout.formulas.isEmpty)
        #expect(layout.text.contains(source))
    }
    @Test func whitespaceDoesNotBecomeTheScriptOrFractionArgument() {
        let compact = MathTypesetting(#"x^{2}+\frac{1}{2}"#)
        let spaced = MathTypesetting(#"x ^ {2}+\frac {1} {2}"#)
        #expect(compact.supported && spaced.supported)
        #expect(compact.box.glyphs.map(\.text) == spaced.box.glyphs.map(\.text))
        #expect(compact.height == spaced.height)
    }
    @Test func escapedDollarInsideTextDoesNotCloseInlineMath() {
        let parsed = MathMarkup.inline(#"Cost $\text{\$5}+x$ today"#)
        #expect(parsed.formulas.count == 1)
        #expect(parsed.formulas.first?.source == #"\text{\$5}+x"#)
    }
    @Test func nestedMatrixInsideAlignedRemainsOneEnvironment() {
        #expect(
            MathTypesetting(
                #"\begin{aligned}A&=\begin{pmatrix}1&2\\3&4\end{pmatrix}\\b&=2\end{aligned}"#
            ).supported)
    }
}
