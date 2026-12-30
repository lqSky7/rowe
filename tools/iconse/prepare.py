#!/usr/bin/env python3
"""Produce the deterministic semantic manifest. Use verified art plus explicitly reviewed, user-authorized released artwork with complete notices."""
import argparse, hashlib, json, pathlib, re
ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT/"RoweApp/RoweShared/Icons/Assets/RoweIconSe.bundle"
# Reviewed semantic aliases. No broad stem, substring, similarity or 'default glyph' fallback.
# These identify actual glyphs, not permission to substitute search-off for Search, etc.
ALIASES = """
alarm alarm
archivebox archive
arrow.clockwise refresh
arrow.down arrow-down
arrow.down.circle arrow-circle-down
arrow.left arrow-left
arrow.left.to.line arrow-left-to-line
arrow.right arrow-right
arrow.right.circle arrow-right-circle
arrow.triangle.2.circlepath cloud-sync
arrow.up arrow-up
arrow.up.right arrow-up-right
arrow.up.right.square external-link
arrow.uturn.backward undo
arrow.uturn.forward redo
bell notification
bell.slash notification-off
bolt bolt
bookmark bookmark
books.vertical books
calendar apple-calendar
calendar.badge.checkmark calendar-check
calendar.badge.plus calendar-plus
chart.bar bar-chart
chart.pie pie-chart
checkmark check
checkmark.circle check-circle
checkmark.shield shield-check
checkmark.square checkmark-square
chevron.down chevron-down
chevron.left chevron-left
chevron.left.forwardslash.chevron.right code
chevron.right chevron-right
chevron.up.chevron.down chevron-up-chevron-down
clock clock
clock.arrow.circlepath history
command key-command
cpu memorychip
curlybraces curlybraces
dial.medium gauge-medium
doc document
doc.on.clipboard clipboard-paste
doc.on.doc copy
doc.plaintext doc-plaintext
doc.text note-text
doc.text.magnifyingglass doc-text-magnifyingglass
ellipsis more
envelope email
exclamationmark.circle alert-circle
exclamationmark.triangle warning
eye visibility
eye.slash visibility-off
flame flame
gearshape settings
globe globe
graduationcap school
hammer hammer
heart heart
hourglass hourglass-empty
house home
info.circle info
key key
ladybug bug-report
lightbulb lightbulb
line.3.horizontal.decrease line-3-horizontal-decrease-circle
list.bullet list
list.bullet.clipboard checklist
lock lock
lock.open lock-open
lock.slash lock-slash
magnifyingglass search
mic mic
moon moon-stars
paintbrush paintbrush
paintbrush.pointed paintbrush-pointed
pause pause
pencil pencil-tip
person user
person.2 users
person.badge.plus user-plus
person.circle user-circle
photo photo
photo.badge.plus photo-badge-plus
pin pin
play play
plus add
plus.square.on.square plus-square-on-square
rectangle rectangle
rectangle.3.group rectangle-3-group
rectangle.fill.on.rectangle multiple-pages
rectangle.grid.1x2 rectangle-split-1x2
rectangle.on.rectangle multiple-pages
rectangle.portrait.and.arrow.right log-out
rectangle.portrait.on.rectangle.portrait multiple-pages
rectangle.stack square-stack-3d-up
safari safari
server.rack server
shield shield
slider.horizontal.3 sliders
sparkles sparkles
square.and.arrow.up share
square.and.pencil square-and-pencil
square.grid.2x2 grid
square.inset.filled rectangle-inset-filled
square.stack square-stack
star star
stop stop
sun.max sun
tag label
terminal terminal
trash delete
tray inbox
tray.full tray-full
tv monitor
waveform waveform-path
xmark close
xmark.circle xcircle
""".strip().splitlines()
# These exact released motifs were manually reviewed against the published gallery.
# The owner authorized reuse of the published library. The iconSe README permits
# distributing art marked unverified while retaining ALL notices and not asserting
# an underlying author. This is deliberately an explicit allowlist, not a switch
# that implicitly permits new unverified slots on future library updates.
PUBLISHED_APPROVED = {
    "alarm": "alarm",
    "arrow.clockwise": "refresh",
    "arrow.down": "arrow-down",
    "arrow.left": "arrow-left",
    "arrow.right": "arrow-right",
    "arrow.up": "arrow-up",
    "arrow.up.right": "arrow-up-right",
    "bell": "notification",
    "bolt": "bolt",
    "bookmark": "bookmark",
    "books.vertical": "books",
    "chart.bar": "bar-chart",
    "chevron.down": "chevron-down",
    "chevron.left": "chevron-left",
    "chevron.right": "chevron-right",
    "chevron.up.chevron.down": "chevron-up-chevron-down",
    "clock": "clock",
    "clock.arrow.circlepath": "history",
    "curlybraces": "curlybraces",
    "doc": "document",
    "doc.on.doc": "copy",
    "doc.plaintext": "doc-plaintext",
    "doc.text.magnifyingglass": "doc-text-magnifyingglass",
    "ellipsis": "more",
    "exclamationmark.triangle": "warning",
    "eye": "visibility",
    "flame": "flame",
    "gearshape": "settings",
    "globe": "globe",
    "hammer": "hammer",
    "heart": "heart",
    "house": "home",
    "info.circle": "info",
    "key": "key",
    "lightbulb": "lightbulb",
    "lock": "lock",
    "lock.open": "lock-open",
    "lock.slash": "lock-slash",
    "magnifyingglass": "search",
    "mic": "mic",
    "paintbrush": "paintbrush",
    "paintbrush.pointed": "paintbrush-pointed",
    "pause": "pause",
    "photo": "photo",
    "photo.badge.plus": "photo-badge-plus",
    "pin": "pin",
    "play": "play",
    "plus": "add",
    "plus.square.on.square": "plus-square-on-square",
    "rectangle": "rectangle",
    "rectangle.3.group": "rectangle-3-group",
    "safari": "safari",
    "server.rack": "server",
    "shield": "shield",
    "slider.horizontal.3": "sliders",
    "sparkles": "sparkles",
    "square.grid.2x2": "grid",
    "square.stack": "square-stack",
    "star": "star",
    "stop": "stop",
    "sun.max": "sun",
    "terminal": "terminal",
    "trash": "delete",
    "tray.full": "tray-full",
    "xmark": "close",
}
# Explicitly isolated interaction surfaces: sidebar/Quick Open/settings/navigation/tabs.
# Other rest-only controls never spend CPU on animations or ship unused timelines.
MOTION = set("""doc-badge-plus note-text doc-richtext book-pages checklist apple-calendar check-circle checkmark-square rosette cloud person-2-wave-2 users user user-circle folder number star-circle trash-circle tablecells pie-chart textformat waveform-and-magnifyingglass waveform-path-ecg text-alignleft repeat-circle plus-circle text-magnifyingglass chart-stacked-bar sidebar-left key-command pin-slash list-bullet-rectangle square-and-pencil checkmark-seal palette check circle folder-open folder-badge-plus stopwatch lock-shield table chevron-up arrow-up-left line-3-horizontal add-aphoto plus-circle rectangle-split-3x1 ticket xcircle arrow-clockwise-circle arrow-circle-down repeat checkmark-square person-badge-key lock-badge-plus log-out sparkle trash-circle arrow-up-arrow-down ellipsis-circle share stop-circle folder user-plus cloud-sync school photo-on-rectangle multiple-pages external-link shield-check""".split())
MOTION.update("""home pin settings lock lock-open lock-slash search notification info visibility warning history photo-badge-plus sliders sun refresh arrow-up arrow-right arrow-down arrow-left arrow-up-right chevron-down chevron-left chevron-right books more copy photo star add close delete stop sparkles grid square-stack doc-text-magnifyingglass server terminal""".split())
# Activated by the Mac document inspector and open-document tab strip.
MOTION.update({"list", "paperclip", "doc-plaintext"})
# Persistent, explicitly activated document formatting, sidebar, inspector and settings controls.
MOTION.update("""arrow-up-to-line arrowtriangle-right code decrease-indent document increase-indent key line-diagonal link list-number minus minus-rectangle paintbrush plus-square-on-square rectangle square-stack-3d-up tablecells-badge-ellipsis text-aligncenter text-alignright text-justify x-squareroot""".split())
BLOBS={"iconse.js":"83875dbce23edc043dcebc610eb42163135bbcdf","catalog.json":"3e86851e04fae2f3d053cf0a0d29bddbb92fa6ee","THIRD-PARTY.txt":"643df3e261c9f2b2b4cc2b9aa6581da0c3d9191f"}
def blob(data):return hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()
def main():
 p=argparse.ArgumentParser();p.add_argument("dist",type=pathlib.Path);a=p.parse_args()
 for f,sha in BLOBS.items():assert blob((a.dist/f).read_bytes())==sha,f
 entries={e["name"]:e for e in json.loads((a.dist/"catalog.json").read_bytes())};assert len(entries)==1170
 allnames=set()
 for source in (ROOT/"RoweApp").rglob("*.swift"):
  if "Tests" in source.parts or source.name.startswith("RoweIconSe") or "RoweRuneIconCatalog" in source.name:continue
  txt=source.read_text();allnames.update(re.findall(r'(?:RoweIcon\(\s*|RoweKineticIcon\(\s*|system(?:Name|Image):\s*|(?:icon|symbol)(?:Name)?:\s*)"([a-zA-Z0-9_.]+)"',txt))
 # Alias seed is the existing filled-pack symbolic coverage, plus inspected dynamic source enums.
 s=(ROOT/"RoweApp/RoweShared/Icons/RoweRuneIconCatalog.swift").read_text();allnames.update(re.findall(r'^        "([\w.]+)": "',s,re.M))
 extra=ROOT/"tools/iconse/semantic-seeds.txt"
 if extra.exists():allnames.update(x for x in extra.read_text().split() if re.fullmatch(r'[\w.]+',x))
 specials=dict(x.split() for x in ALIASES);allnames.update(specials);normalized=sorted({n.removesuffix(".fill") for n in allnames if n!="fill"})
 alias={};unmapped={};verified={n for n,e in entries.items() if e['artwork']['status']=='verified'}
 # Discrete directions of an actual directional glyph remain one canonical source and timeline.
 rotated={"arrow.down.to.line":("arrow-up-to-line",180)}
 for n in normalized:
  slug=n.replace('.','-'); target=specials.get(n,slug);deg=0
  if n in rotated:target,deg=rotated[n]
  if target in verified or (PUBLISHED_APPROVED.get(n)==target and target in entries):alias[n]=[target,deg]
  else:unmapped[n]="not a UI icon (math parser token)" if n=="lim" else "no published exact semantic mapping; native original preserved"
 required={x[0] for x in alias.values()};OUT.mkdir(exist_ok=True,parents=True)
 j={"upstream":"lqSky7/iconSe","galleryCommit":"fd524a73b504240978382ebd218ea727467dd03c","mainCommit":"a4ed29200b2475d72eaded2e5bde13d5c01b26ad","distTree":"d4c8cf166d42f9279af00892a5e696dd8cd0fae7","blobIDs":BLOBS,
 "sourceNames":sorted(required),"motion":sorted(required&MOTION),"aliases":alias,"unmapped":unmapped,
 "reviewedPublishedAliases":{k:v for k,v in PUBLISHED_APPROVED.items() if k in alias and v not in verified}, "artwork":{name:entries[name]["artwork"] for name in sorted(required)},"animation":{name:entries[name]["animation"] for name in sorted(required)}}
 dest=ROOT/"tools/iconse/sources.json";dest.write_text(json.dumps(j,indent=2,ensure_ascii=False)+"\n")
 (OUT/"THIRD-PARTY.txt").write_bytes((a.dist/"THIRD-PARTY.txt").read_bytes())
 print(f"{len(alias)} semantic roots, {len(required)} genuine glyphs ({len(required&MOTION)} motion); {len(unmapped)} explicit SF exceptions")
if __name__=="__main__":main()
