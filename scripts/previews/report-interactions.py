"""Annotate captured evidence without changing the original screenshot files."""
from pathlib import Path
import hashlib
import json
import shutil
from PIL import Image
from reportlab.pdfgen import canvas
from reportlab.lib.colors import HexColor, white
from reportlab.lib.utils import ImageReader, simpleSplit
from pypdf import PdfReader, PdfWriter
from pypdf.generic import ArrayObject, BooleanObject, DictionaryObject, FloatObject, NameObject, NumberObject, TextStringObject

ROOT = Path(__file__).resolve().parents[2]
QA = ROOT / "dist/reviews/flash/2026-11-06-human-qa"
OUT = QA / "sting-interaction-review.pdf"
ARCHIVE = QA / "archive/sting-interaction-review-six-page.pdf"
if OUT.exists() and not ARCHIVE.exists():
    ARCHIVE.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(OUT, ARCHIVE)
PAGE_COUNT = 10
current_page = 0
notes = []
W, H = 1120, 840
INK, MUTED, BLUE, GREEN = map(HexColor, ["#14283B", "#586976", "#1975AD", "#137861"])
BG, LINE = map(HexColor, ["#F4F7FA", "#DCE4EB"])
c = canvas.Canvas(str(OUT), pagesize=(W, H))
c.setTitle("Sting interaction review - recommendations and Conductor comparison")
c.setAuthor("Sting review")


def text(value, x, y, size=12, color=INK, bold=False):
    c.setFillColor(color)
    c.setFont("Helvetica-Bold" if bold else "Helvetica", size)
    c.drawString(x, H-y-size, value)


def para(value, x, y, width, size=12, color=INK, leading=None):
    leading = leading or size*1.4
    for line in simpleSplit(value, "Helvetica", size, width):
        text(line, x, y, size, color)
        y += leading
    return y


def card(x, y, width, height, color=white):
    c.setFillColor(color); c.setStrokeColor(LINE); c.setLineWidth(.7)
    c.roundRect(x, H-y-height, width, height, 10, fill=1, stroke=1)


def shot(name, x, y, width, crop=None):
    im = Image.open(QA/name)
    if crop: im = im.crop(crop)
    height = width*im.height/im.width
    c.drawImage(ImageReader(im), x, H-y-height, width=width, height=height)
    c.setStrokeColor(LINE); c.setLineWidth(.8); c.rect(x, H-y-height, width, height, fill=0, stroke=1)
    return height


def pin(number, x, y, end=None):
    c.setStrokeColor(BLUE); c.setFillColor(BLUE); c.setLineWidth(1.4)
    if end: c.line(x, H-y, end[0], H-end[1])
    c.circle(x, H-y, 11, stroke=0, fill=1)
    c.setFillColor(white); c.setFont("Helvetica-Bold", 11)
    c.drawCentredString(x, H-y-4, str(number))


def page(n, title, subtitle):
    global current_page
    current_page = n
    c.setFillColor(BG); c.rect(0, 0, W, H, fill=1, stroke=0)
    text("STING / INTERACTION REVIEW", 48, 25, 10, BLUE, True)
    context="06 NOV 2026  |  DESIGN RECOMMENDATIONS" if n>=7 else "06 NOV 2026  |  GEMINI 3.8 FLASH + LIVE MAC APP"
    text(context, 730, 25, 9, MUTED)
    text(title, 48, 53, 29, INK, True)
    para(subtitle, 48, 94, 1024, 12, MUTED)
    c.setStrokeColor(LINE); c.line(48, 37, 1072, 37)
    text("Local review. Original captures retained; annotations are overlays. Reference sites are not hands-on app tests.", 48, 812, 9, MUTED)
    text(f"{n} / {PAGE_COUNT}", 1033, 812, 9, MUTED)


def note(title, body, y):
    # Real PDF comments, separate from the visible numbered callout graphics.
    notes.append({"page":current_page-1,"title":title,"body":body,"y":y})


def source_link(title, url, x, y, width=1024):
    para(title,x,y,width,10,BLUE)
    c.linkURL(url,(x,H-y-16,x+width,H-y+2),relative=0)


def arrow(x1,y1,x2,y2):
    c.setStrokeColor(BLUE); c.setLineWidth(1.5)
    c.line(x1,H-y1,x2,H-y2)
    import math
    angle=math.atan2(y2-y1,x2-x1)
    for delta in [-.55,.55]:
        c.line(x2,H-y2,x2-8*math.cos(angle+delta),H-y2+8*math.sin(angle+delta))


def step(title, body, x, y, width=300, height=85):
    card(x,y,width,height)
    text(title,x+15,y+13,14,BLUE,True)
    para(body,x+15,y+36,width-30,11,MUTED)


page(1, "From feature map to four concrete fixes", "Flash proposed eight failure hypotheses. Source checks and a native walkthrough separated real friction from map-only assumptions.")
card(48, 136, 1024, 250)
text("LIVE APP / IMMEDIATE TYPING AFTER OPENING COMPOSE", 68, 151, 10, BLUE, True)
shot("screenshots/sting-11-immediate-typing.png", 68, 176, 900)
pin(1, 875, 204, (704, 223))
text("All words arrived in one shortcut + typing sequence.", 68, 362, 11, MUTED)
items = [
    ("Readable control names", "Commands, choices, settings and resource rows now expose human names. Settings also announce their current values; model controls announce the selected option."),
    ("Immediate compose focus", "Non-document resources open compose without waiting for a document request to the daemon. Existing document and hex-editor close checks remain in place."),
    ("Return to an unfinished draft", "Automatic background hiding now remembers an authored floating draft and restores the same editor on app activation. Explicit dismissal clears that restoration intent."),
    ("Jump to latest output", "Scrolling away from a docked session reveals a return action. Activating it restores tail-following and removes the button.")
]
for i, (title, body) in enumerate(items):
    x, y = 48+(i%2)*524, 410+(i//2)*145
    card(x,y,500,126)
    text(f"0{i+1}  {title}",x+18,y+16,16,GREEN,True)
    para(body,x+18,y+47,462,12)
card(48, 714, 1024, 73)
text("VERIFICATION", 66, 728, 10, BLUE, True)
para("52 focused tests across 7 suites passed. The native accessibility check passed. A signed app was rebuilt and exercised live. Physical microphone capture and external-field dictation were not tested in this pass.",66,748,988,11)
c.showPage()

page(2, "Visible labels should be the names people hear", "The visual design barely changes here. The fix is in the OS accessibility tree used by screen readers and interaction tools.")
shot("screenshots/sting-08-palette-fixed.png",48,145,460)
shot("screenshots/sting-09-settings-fixed.png",548,145,524)
pin(1,470,248,(420,239)); pin(2,1028,402,(995,380))
card(48,595,460,170)
text("1  Command palette",66,612,16,BLUE,True)
para("Before: run - 0, run - 1 and other list indices.\nAfter: Move Pane Divider Left, Move Pane Divider Right, and each actual command title.",66,645,420,12)
para("Captured native state confirms the names. Search, keyboard choice and the dispatch index still work independently.",66,706,420,11,MUTED)
card(548,645,524,120)
text("2  Settings",566,662,16,BLUE,True)
para("Before: Resource - appearance.theme and down - appearance.glassOpacity. After: Theme, Light and Decrease Tint opacity, 30%. Clicking Theme opened choices named Sting, Gruvbox and Light, selected.",566,694,485,12)
c.showPage()

page(3, "Scroll into history. Return to the live tail.", "Actual output from a harmless local 80-line shell loop. These are cropped native captures of the session pane.")
text("A / SCROLLED UP",48,129,10,BLUE,True)
shot("screenshots/sting-12-jump-latest.png",48,152,1024,crop=(480,1492,3376,2405))
pin(1,927,385,(1002,385))
para("1  The return action stays above the input, inside the transcript. It is also named Jump to latest output in the OS tree.",48,485,1024,11,MUTED)
text("B / AFTER ACTIVATING JUMP TO LATEST",48,523,10,GREEN,True)
shot("screenshots/sting-13-followed-output.png",48,546,1024,crop=(480,1840,3376,2405))
para("The transcript returned to its last lines and the action disappeared. The input remains empty; the test invoked no model provider.",48,760,1024,11,MUTED)
c.showPage()

page(4, "Reference patterns worth carrying into Sting", "Screenshots of official public product pages, captured November 6. These illustrate interaction patterns, not benchmark claims.")
shot("references/raycast-product.jpg",48,146,492)
shot("references/warp-blocks.jpg",580,146,492)
pin(1,458,407,(425,413)); pin(2,1003,333,(958,333))
text("Raycast / action discoverability",48,440,16,BLUE,True)
para("Selection, preview and primary action share one surface. Transfer: expose a contextual action list with readable titles and shortcuts instead of asking people to remember commands.",48,469,492,12)
text("Warp / legible execution blocks",580,440,16,BLUE,True)
para("Commands, reads and edits have distinct block boundaries and local actions. Transfer: keep tool state and relevant actions beside each operation, including approvals and failures.",580,469,492,12)
shot("references/flow-clean.jpg",48,565,390)
pin(3,302,732,(286,735))
text("Wispr Flow / a recognizable capture state",470,575,16,BLUE,True)
para("The public demo makes voice capture a compact, visible state. Transfer: keep listening, processing, inserted and recovered-draft states clearly distinguishable, with a visible destination.",470,607,602,12)
para("Sources: Raycast action-panel manual; Warp's block-model article (April 29, 2026); Wispr Flow's first-dictation guide. Click below to open the official pages.",470,692,602,10,MUTED)
for label,url,x in [
    ("Raycast manual","https://manual.raycast.com/action-panel",470),
    ("Warp block model","https://www.warp.dev/blog/block-model-behind-warps-agentic-development-environment",625),
    ("Flow guide","https://docs.wisprflow.ai/articles/6409258247-flow-bubble-requirements",800),
]:
    text(label,x,738,11,BLUE,True)
    c.linkURL(url,(x,H-752,x+140,H-737),relative=0)
c.showPage()

page(5, "What Flash got right - and what code ruled out", "The model reviewed the full map, with prior findings supplied as corrections. It did not receive screenshots or private workspace data.")
rows = [
    ("01  Tab steals mention completion", "Ruled out in source", "Composer suggestions handle Return and Tab before toolbar traversal. Pane shortcuts are scoped separately."),
    ("02  Bare y/n declines background approval", "Ruled out in source", "Confirmation and notification bindings are separate scopes; the inbox resolves its own keys only while active."),
    ("03  Draft destination ambiguity", "Design follow-up", "Authored drafts already keep their context and inline resource references. Global/orchestrator destination clarity still deserves a persistent label."),
    ("04  Floating draft disappears on app switch", "Changed", "Background hiding can retain a restoration intent. Returning activates the same draft editor. The app-switch round trip preserved text and focus."),
    ("05  Fallback dictation overwrites text", "Ruled out in source", "appendDictation inserts after existing text. Voice insertion also preserves its initial draft and selection. Physical microphone acceptance remains open."),
    ("06  No way back to streaming tail", "Fixed and used live", "Added the visible and accessible Jump to latest action. Native output scroll and activation were captured."),
    ("07  Prose changes pinned pane mode", "Ruled out in source", "ViewIntent parses an explicit column shortcut and changes metric columns. It does not select Hex, Markdown or Chart pane modes."),
    ("08  External settings clobber UI edits", "Already covered", "Existing settings merging, file revisions and UI refresh have regression coverage. Those focused tests passed again.")
]
y=144
for title,status,body in rows:
    card(48,y,1024,74)
    text(title,64,y+11,12,INK,True)
    text(status,787,y+11,11,GREEN,True)
    para(body,64,y+34,984,11,MUTED)
    y+=80
c.showPage()

page(6, "The next interaction pass has a clear target", "Keep the operation map tied to evidence: trigger, state, visible feedback, destination, recovery and the next available action.")
shot("references/zed.jpg",48,148,492)
text("Zed / useful empty states",48,442,16,BLUE,True)
para("Its official getting-started guide describes empty panes with clear actions and commands. Transfer: Sting's initial resource pane should teach the next useful action using the selected resource's capabilities.",48,473,492,12)
para("Reference: https://zed.dev/docs/",48,565,492,10,MUTED)
card(580,148,492,440)
text("Recommended next work",600,168,19,BLUE,True)
queue = [
    ("Always-visible destination", "Show resource/session plus local or remote execution target beside input, including the global orchestrator case."),
    ("Contextual empty-pane actions", "Offer compose, run, open or inspect actions according to resource capabilities. Show the shortcut alongside each action."),
    ("Microphone acceptance", "Exercise focused external fields, focus changes, no target, long speech, rapid restart and recovery with real audio."),
    ("Native interaction consistency", "Investigate intermittent automation frame lookup on main-canvas virtual controls. Visual clicks worked after window activation; palette and settings labels were verified live.")
]
y=207
for title,body in queue:
    text(title,600,y,13,INK,True)
    y=para(body,600,y+22,448,11,MUTED)+19
card(48,625,1024,154)
text("EVIDENCE AND LIMITS",66,644,10,BLUE,True)
para("Reviewed model: gemini-3.8-flash. API returned STOP. Eight hypotheses were checked independently. Original captures and native accessibility snapshots are stored beside this report, with a SHA-256 manifest. Annotated pages crop only for relevance; screenshots are not synthesized.",66,667,984,12)
para("The walkthrough created an Interaction review workspace and used a harmless local shell loop. No external message was sent by Sting. A screenshot is a point-in-time observation; it does not prove every permission, microphone or provider path. Precise timed background-hide restoration still merits a dedicated live acceptance pass.",66,724,984,11,MUTED)
c.showPage()

page(7, "Conductor: keep a task's work together", "Official product-page screenshot, cropped to the complete app illustration. Numbered notes translate the layout into Sting recommendations.")
bounds=json.loads((QA/"references/conductor-hero-bounds.json").read_text())
hero_crop=(int(bounds["x"]),int(bounds["y"]),int(bounds["x"]+bounds["width"]),int(bounds["y"]+bounds["height"]))
shot("references/conductor-full.jpg",48,148,710,crop=hero_crop)
pin(1,85,243,(137,270))
pin(2,441,211,(441,270))
pin(3,690,285,(669,320))
pin(4,487,533,(459,500))
transfers=[
    ("1  Task-first navigation", "Let a selected task become the working scope. Keep the full resource graph one step away. R03 / P1"),
    ("2  Conversation with evidence", "Keep the prompt, actions, changed files and result in the same task history. R05 + R06 / P2"),
    ("3  A useful right panel", "Make inspection contextual: changes, checks and preview for coding; health and output for infrastructure. R05 / P2"),
    ("4  Controls beside the input", "Show the destination and interpreted action before submission. Keep settings available without making every action depend on hover. R01 / P1")
]
for i,(title,body) in enumerate(transfers):
    y=148+i*114
    card(782,y,290,102)
    text(title,796,y+12,13,BLUE,True)
    para(body,796,y+37,262,11)
    note(title,body+" This is a design recommendation for Sting, not a claim that Conductor's native app was exercised.",y+12)
source_link("Conductor: official product page and interface illustration", "https://www.conductor.build/",48,626,710)
source_link("Workflow: workspace scope, review, checks and archive", "https://www.conductor.build/docs/concepts/workflow",48,648,710)
card(48,689,1024,94)
text("CURRENT PRODUCT STATUS / VERIFIED NOVEMBER 6",66,704,10,BLUE,True)
para("Conductor's November 4 announcement says Cloud becomes read-only November 13 and shuts down November 20; local updates continue into early 2027. Use its interaction patterns as reference. Keep Sting's own history and exports independent.",66,725,984,11)
source_link("Official announcement and dates", "https://www.conductor.build/changelog/0.93.0-conductor-is-joining-meta",66,761,984)
c.showPage()

page(8, "Make the destination obvious before Enter", "Recommendations on an actual Sting capture. Blue callouts identify proposed changes; no replacement UI is painted into the screenshot.")
shot("screenshots/sting-11-immediate-typing.png",48,148,1024)
pin(1,780,181,(645,211))
pin(2,163,380,(152,314))
pin(3,1016,380,(1021,314))
proposals=[
    ("1  R01 / Persistent destination", "Add a compact line above input: task or conversation, local/remote machine and working directory. If the draft stays pinned while selection changes, say so.", "Done when: choose B while drafting for A; the visible target and actual execution both remain A until an explicit retarget."),
    ("2  R01 / Explain Automatic", "Keep Automatic available, but show its current decision: Message or Shell command. Put the selected approval policy in the same readable summary.", "Done when: typing a shell command updates the displayed decision before submission; switching mode preserves every word."),
    ("3  R01 / Name the primary action", "Use Send, Run or Stop beside the primary action. Show the Return / Shift+Return behavior where a new user can discover it.", "Done when: visible text, screen-reader name and the dispatched operation agree, including running-command and disabled states.")
]
for i,(title,body,acceptance) in enumerate(proposals):
    x=48+i*350
    card(x,418,324,238)
    text(title,x+16,434,13,BLUE,True)
    y=para(body,x+16,465,292,12)
    para(acceptance,x+16,y+17,292,11,GREEN)
    note(title,body+" "+acceptance,420+i*85)
card(48,682,1024,101)
text("BUILD ON WHAT STING ALREADY HAS",66,698,10,BLUE,True)
para("Draft pinning, route controls, approval policy and CommandLocation already exist. Extend their presentation and accessibility through one shared summary; keep the displayed target tied to the exact destination used at submit time. Reserve layout space so the summary cannot overlap text, suggestions or the send target.",66,721,984,12)
c.showPage()

page(9, "Voice should always end somewhere understandable", "Proposed feedback and acceptance flow. Sting already captures and revalidates destinations; this recommendation makes each outcome visible and testable.")
step("Hold the microphone shortcut", "Snapshot the focused text field or Sting draft before showing an overlay.",48,151)
step("Listening + destination", "Show the target app/field, a responsive waveform and an explicit cancel action.",398,151)
step("Release / processing", "Finalize once. Keep the captured destination; do not silently choose a new field.",748,151,324)
arrow(348,193,398,193); arrow(698,193,748,193)
step("Revalidate the original target", "Is the same editable field or the same Sting draft still focused?",748,280,324)
arrow(910,236,910,280)
step("Insert once into that field", "Show a short success state. Pasting does not press Enter or submit the host form.",748,427,324)
arrow(910,365,910,427); text("YES",925,386,10,GREEN,True)
step("Recover into an unsent draft", "Explain why insertion changed: focus moved, field unsupported or permission missing. Keep prior text.",398,427,300)
arrow(748,322,548,322); arrow(548,322,548,427); text("NO / UNSAFE TO INSERT",565,300,10,BLUE,True)
note("R02 / P1 - Voice destination and recovery", "Show listening, processing, inserted and recovered-draft states with destination. Revalidate the original focus; insert exactly once; never auto-submit. Verify focus changes, unsupported fields, denied permission, cancellation, long speech and clipboard restoration with physical microphone input.",285)
card(48,554,492,220)
text("R02 / First implementation slice",66,571,16,BLUE,True)
para("Reuse DictationDestination and VoiceOverlayState. Add one destination description and one delivery outcome rather than another voice editor or routing path.",66,607,456,12)
para("Acceptance: supported external field, changed focus, no target, denied access, cancel during processing and an existing Sting draft. Each case must preserve text and show one clear result.",66,678,456,11,GREEN)
card(580,554,492,220)
text("R04 / Show who needs attention",598,571,16,BLUE,True)
para("Build on the existing inbox and Running view: Running, Waiting for you, Needs review, Failed and Completed. A click opens the exact task, approval or failure without submitting an existing draft.",598,607,456,12)
para("Use words as well as color. Keep completion separate from approval and from verified success; never infer passed checks from a finished model response.",598,695,456,11,GREEN)
note("R04 / P1 - Actionable attention queue", "Extend the existing inbox and Running view. Expose a single explicit next action per item. Preserve drafts when opening another task; do not auto-approve requests. Labels must reflect recorded state, not only animation or color.",585)
c.showPage()

page(10, "Build order: clarity first, then richer orchestration", "Eight recommendations, ranked by likely interaction value. Scope is relative, not a delivery promise. P1 precedes P2; none below is declared implemented.")
plan=[
    ("R01", "P1 / Small", "Destination, route and primary action", "Compose summary matches the submitted target and operation; selection changes never silently retarget an authored draft."),
    ("R02", "P1 / Medium", "Voice destination and recovery feedback", "Every capture reaches inserted, recovered or cancelled exactly once. Real-microphone and external-field cases pass."),
    ("R03", "P1 / Medium", "Task focus with progressive inspection", "Opening a task concentrates its chat/output and relevant inspector. Back restores tree selection, scroll and unsent input."),
    ("R04", "P1 / Small", "One actionable attention queue", "Approvals, failures and review requests have readable states and a direct next action. Existing inbox remains the owner."),
    ("R05", "P2 / Medium", "Evidence-backed completion", "Task summary distinguishes agent finished, command exit, checks and human review. Unrun checks remain unknown."),
    ("R06", "P2 / Large", "Local changes and anchored review comments", "Show a baseline diff before applying edits. Comments retain file/line context and become an unsent agent follow-up."),
    ("R07", "P2 / Large", "Isolation before parallel file edits", "Separate branch/worktree and process ownership per task. Same-file and port collisions are visible; cancelling one task leaves others running."),
    ("R08", "P2 / Medium", "Durable history, archive and portable export", "Restore task context after restart; distinguish hiding from deletion. Validate an exported conversation by importing it into a fresh test workspace.")
]
y=144
for code,priority,title,acceptance in plan:
    card(48,y,1024,70)
    text(code,64,y+13,12,BLUE,True)
    text(priority,114,y+13,11,GREEN,True)
    text(title,270,y+11,13,INK,True)
    para(acceptance,270,y+33,782,10.5,MUTED)
    note(code+" / "+priority+" - "+title,"Recommendation: "+title+". Acceptance: "+acceptance,y+8)
    y+=77
text("REFERENCE-TO-STING TRANSLATION",48,773,9,BLUE,True)
para("Conductor: task scope, review and checks. Raycast: discoverable actions. Wispr Flow: capture feedback. Zed: useful empty states. Sting: keep one resource graph, one draft owner and explicit execution destinations.",280,771,792,9,MUTED)
c.showPage()
c.save()

# Keep recommendation notes editable in ordinary PDF comment panels.
writer=PdfWriter(clone_from=str(OUT))
for index,item in enumerate(notes):
    x,y=1084,item["y"]
    annotation=DictionaryObject({
        NameObject("/Type"):NameObject("/Annot"),NameObject("/Subtype"):NameObject("/Text"),
        NameObject("/Rect"):ArrayObject([FloatObject(x),FloatObject(H-y-16),FloatObject(x+16),FloatObject(H-y)]),
        NameObject("/Contents"):TextStringObject(item["title"]+"\n\n"+item["body"]),
        NameObject("/T"):TextStringObject("Sting interaction recommendations"),
        NameObject("/Subj"):TextStringObject(item["title"]),
        NameObject("/NM"):TextStringObject("sting-recommendation-"+str(index+1)),
        NameObject("/Name"):NameObject("/Comment"),NameObject("/Open"):BooleanObject(False),
        NameObject("/F"):NumberObject(4),
        NameObject("/C"):ArrayObject([FloatObject(.1),FloatObject(.46),FloatObject(.68)])
    })
    writer.add_annotation(page_number=item["page"],annotation=annotation)
annotated=OUT.with_suffix(".annotated.pdf")
with annotated.open("wb") as file: writer.write(file)
annotated.replace(OUT)
reader=PdfReader(OUT)
comments=[annotation.get_object() for page in reader.pages for annotation in page.get("/Annots",[]) if annotation.get_object().get("/Subtype")=="/Text"]
assert len(reader.pages)==PAGE_COUNT and len(comments)==len(notes)
assert all(comment.get("/Contents") for comment in comments)
(QA/"recommendation-annotations.json").write_text(json.dumps({"recommendations":plan,"comments":notes},indent=2)+"\n")

files=[]
for folder in ["screenshots", "references"]:
    for file in sorted((QA/folder).iterdir()):
        if file.suffix.lower() not in [".jpg", ".png"]: continue
        files.append({"path":str(file.relative_to(QA)),"sha256":hashlib.sha256(file.read_bytes()).hexdigest(),"size":Image.open(file).size})
(QA/"screenshot-manifest.json").write_text(json.dumps({"captured":"2026-11-06","files":files},indent=2)+"\n")
print(OUT)
