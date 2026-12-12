import Testing
import StingProtocol

struct ReadOnlyFindTests {
    @Test func projectSearchWithPruningAndDiscardedStderrIsAutomatic() {
        let command =
            #"find /Users/example -type d \( -name Library -o -name .Trash -o -name node_modules -o -name .git -o -name .cache \) -prune -o -iname '*fixture*' -print 2>/dev/null"#
        #expect(!ApprovalMode.automatic.requiresShellApproval(command))
        #expect(ApprovalMode.automatic.requiresShellApproval(command, remote: true))
        #expect(ApprovalMode.ask.requiresShellApproval(command))
    }
    @Test(arguments: [
        "find .", "find '/tmp/project folder' -type d -iname '*fixture*' -print",
        #"/usr/bin/find -P /tmp -maxdepth 3 \( -name .git -o -name node_modules \) -prune -o -name fixture -print0"#,
        "find . -type f -a -name '*.swift' 2> /dev/null",
        #"find . ! \( -type d -o -name '*.txt' \) -print"#,
        "find /tmp /var/tmp -mindepth 1 -maxdepth 2 -type d",
    ])
    func readOnlyFormsAreAutomatic(_ command: String) {
        #expect(!ApprovalMode.automatic.requiresShellApproval(command))
    }
    @Test(arguments: [
        "find . -delete", "find . -exec rm {} +", "find . -execdir sh -c id ;",
        "find . -ok rm {} +", "find . -fprint /tmp/output", "find . -fls /tmp/output",
        "find . -fprintf /tmp/output '%p'", "find . -print > /tmp/output",
        "find . -print 2>/tmp/errors", "find . -print 2>&1", "find . -print 2>>/dev/null",
        "find . -print; touch /tmp/output", "find . -print | sh", "find . -print && id",
        "find $(touch /tmp/output) -print", "find `touch /tmp/output` -print",
        "find . -name *fixture* -print", "find . *", "find . -name '[a]' -exec rm {} +",
        "find . -name x\nrm /tmp/output", "find . -name 'unclosed", "find . -type d ( -name x )",
        "find . -type d -o", "find . -unknown", "find . -name", "find . -maxdepth nope",
        "find . -name x 2>/dev/null; id", "find . -name x 2>/dev/null && id",
        "find . -name x 2>/dev/null | sh", "PATH=/tmp find . -print", "/tmp/find . -print",
        "find -L . -print", "find -H . -print", "find ~/Projects -print",
    ])
    func unsafeOrUnrecognizedFormsStillAsk(_ command: String) {
        #expect(ApprovalMode.automatic.requiresShellApproval(command))
    }
    @Test func parsesArgumentsAsDataAndLimitsNesting() throws {
        let parsed = try #require(
            ReadOnlyFindCommand.parse(#"find '/tmp/space here' -name '*fixture*' -print 2>/dev/null"#)
        )
        #expect(parsed.arguments == ["/tmp/space here", "-name", "*fixture*", "-print"])
        #expect(parsed.discardsErrors)
        #expect(ReadOnlyFindCommand.parse("find . -print")?.discardsErrors == false)
        let deeplyNested =
            "find . " + String(repeating: #"\( "#, count: 40) + "-print "
            + String(repeating: #"\) "#, count: 40)
        #expect(ReadOnlyFindCommand.parse(deeplyNested) == nil)
        #expect(ReadOnlyFindCommand.parse("find " + String(repeating: "x", count: 17_000)) == nil)
    }
}
