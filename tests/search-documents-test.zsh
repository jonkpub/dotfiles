#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
catalog() { "$root/bin/workspace-search" "$@"; }
lookup() { "$WS" monitor "$root" files no no "$1"; }
mkdir -p "$HOME/Projects/demo"
cd "$HOME/Projects/demo"
# A single-page PDF with a text layer. No private documents, third-party fonts
# or pre-generated binaries are required.
body="1 g 0 0 640 250 re f 0 g BT /F1 54 Tf 40 110 Td (LOCAL DOCUMENT) Tj ET"
objects=(
  '<< /Type /Catalog /Pages 2 0 R >>'
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>'
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 640 250] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>'
  "<< /Length ${#body} >>"$'\nstream\n'"$body"$'\nendstream'
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>'
)
doc=$'%PDF-1.4\n'
xref=$'xref\n0 6\n0000000000 65535 f \n'
for i in {1..5}; do
  xref+="$(printf '%010d 00000 n ' ${#doc})"$'\n'
  doc+="$i 0 obj"$'\n'"${objects[i]}"$'\nendobj\n'
done
print -r -- "$doc$xref"'trailer << /Size 6 /Root 1 0 R >>'$'\nstartxref\n'"${#doc}"$'\n%%EOF' > fixture.pdf
pdf=0
image=0
if [[ $OSTYPE == darwin* ]]; then
  /usr/bin/sips -s format png fixture.pdf --out fixture.png >/dev/null
  pdf=1
  image=1
else
  if (( $+commands[pdftotext] )); then pdf=1; fi
  if (( $+commands[tesseract] && $+commands[pdftoppm] )); then
    pdftoppm -singlefile -png fixture.pdf fixture
    image=1
  fi
fi
print 'LOCAL DOCUMENT' > invalid.pdf
print 'LOCAL DOCUMENT' > invalid.jpg
catalog add-text Projects/demo
[[ $(lookup 'text:document') == *'No current matches'* ]]
catalog remove Projects/demo
if (( !pdf && !image )); then
  if (( ! $+commands[tesseract] )); then
    if catalog add-docs Projects/demo 2>/dev/null; then exit 1; fi
  fi
  print 'Local document extraction skipped. Install pdftotext or tesseract and pdftoppm to run this test.'
  exit 0
fi
catalog add-docs Projects/demo
results=$(lookup 'text:document')
[[ $results != *invalid* ]]
if (( pdf )); then [[ $results == *fixture.pdf* ]]; fi
if (( image )); then [[ $results == *fixture.png* ]]; fi
[[ $(catalog refresh) == *'0 new or changed'* ]]
[[ $(catalog) == *'PDF/OCR'* ]]
print "Document search fixtures passed (PDF $pdf, OCR $image)"

if (( pdf && image )); then
  # Convert the synthetic page to an opaque JPEG, then place just that image
  # on a new PDF. There is no text layer or source document in this PDF.
  if [[ $OSTYPE == darwin* ]]; then
    /usr/bin/sips -s format jpeg -z 250 640 fixture.png --out .scan.jpg >/dev/null
  else
    pdftoppm -singlefile -r 72 -jpeg fixture.pdf .scan
  fi
  bytes=$(wc -c < .scan.jpg)
  body="q 640 0 0 250 0 0 cm /Scan Do Q"
  objects[3]='<< /Type /Page /Parent 2 0 R /MediaBox [0 0 640 250] /Contents 4 0 R /Resources << /XObject << /Scan 5 0 R >> >> >>'
  objects[4]="<< /Length ${#body} >>"$'\nstream\n'"$body"$'\nendstream'
  objects[5]="<< /Type /XObject /Subtype /Image /Width 640 /Height 250 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length $bytes >>"$'\nstream'
  print -r -- '%PDF-1.4' > scanned.pdf
  xref=$'xref\n0 6\n0000000000 65535 f \n'
  for i in {1..5}; do
    xref+="$(printf '%010d 00000 n ' "$(wc -c < scanned.pdf)")"$'\n'
    print -r -- "$i 0 obj"$'\n'"${objects[i]}" >> scanned.pdf
    if (( i == 5 )); then
      cat .scan.jpg >> scanned.pdf
      print -r -- $'\nendstream' >> scanned.pdf
    fi
    print -r -- endobj >> scanned.pdf
  done
  end=$(wc -c < scanned.pdf)
  print -r -- "$xref"'trailer << /Size 6 /Root 1 0 R >>'$'\nstartxref\n'"$end"$'\n%%EOF' >> scanned.pdf
  catalog refresh
  [[ $(lookup text:document) != *scanned.pdf* ]]
  catalog remove Projects/demo
  catalog add-scans Projects/demo
  [[ $(lookup text:document) == *scanned.pdf* ]]
  [[ $(catalog status) == *'first-page scans'* ]]
  print 'Opt-in first-page scanned PDF extraction passed'
fi
