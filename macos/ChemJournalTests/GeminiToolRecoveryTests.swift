import Foundation
import Testing
@testable import ChemJournal

@MainActor
struct GeminiToolRecoveryTests {
    @Test func deniedShellFallsBackToAppCalculator() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? fm.removeItem(at:dir) }
        let space = AIJournalWorkspace(base:dir,providerProjects:dir.appending(path:"Registry"))
        try space.prepare(for:.antigravity)
        let fake = dir.appending(path:"agent")
        let script = #"""
        #!/usr/bin/python3 -I
        import json, sys, pathlib, re
        message=json.loads(sys.stdin.readline())['message']['content']
        marker=pathlib.Path('count')
        count=int(marker.read_text()) if marker.exists() else 0
        marker.write_text(str(count+1))
        if count==0:
            print("jetski: permission was auto-denied",file=sys.stderr)
            sys.exit(1)
        if count==1:
            token=re.search(r'"chemjournal":"([0-9A-Fa-f-]{36})"',message).group(1)
            answer=json.dumps(dict(chemjournal=token,tool="calculator",text="6*7"))
        else:
            assert '42.0' in message
            answer="Ergebnis 42"
        print(json.dumps({"event":"result","result":{"status":"SUCCESS","conversation_id":"probe","response":answer}}))
        """#
        try script.write(to:fake,atomically:true,encoding:.utf8)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:fake.path)
        let model = AIChatModel(agent:.antigravity,assistant:.gemini,workspace:space,executable:fake) { [] }
        model.draft = "Rechne 6*7"
        model.send()
        for _ in 0..<500 where model.isRunning { try await Task.sleep(for:.milliseconds(20)) }
        #expect(model.messages.last?.text == "Ergebnis 42")
        #expect(model.messages.contains { $0.role == .notice && $0.text.contains("42.0") })
    }
}
