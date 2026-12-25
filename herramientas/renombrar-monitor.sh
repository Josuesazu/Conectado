#!/bin/bash
# Cambia el nombre con el que macOS muestra un monitor externo (Ajustes > Pantallas, menús…).
# Crea un "override" de pantalla en /Library/Displays: no toca el monitor ni el sistema protegido.
#
# Uso (con el monitor conectado):
#   sudo ./renombrar-monitor.sh "Monitor 27"            # renombra el primer monitor externo
#   sudo ./renombrar-monitor.sh "Monitor 27" VG27AQL3A  # o el que se llame así
#   sudo ./renombrar-monitor.sh --deshacer              # quita los nombres puestos con este script
# Después, desconecta y vuelve a conectar el monitor (o reinicia) para que macOS lo lea.
set -euo pipefail
OVR="/Library/Displays/Contents/Resources/Overrides"

if [[ "${1:-}" == "--deshacer" ]]; then
    [[ $EUID -eq 0 ]] || { echo "Ejecútalo con sudo."; exit 1; }
    grep -rl "Creado por Conectado" "$OVR" 2>/dev/null | while read -r f; do rm -v "$f"; done
    echo "Listo. Reconecta el monitor o reinicia."
    exit 0
fi

NEW_NAME="${1:-Monitor 27}"
MATCH="${2:-}"

# Lee los monitores externos del registro de IOKit (Apple Silicon e Intel).
INFO=$(ioreg -a -l -r -k DisplayAttributes 2>/dev/null | /usr/bin/python3 -c '
import plistlib, sys
data = sys.stdin.buffer.read()
nodes = plistlib.loads(data) if data.strip() else []
seen = set()
def walk(n):
    if isinstance(n, dict):
        p = n.get("DisplayAttributes", {}).get("ProductAttributes")
        if p and p.get("LegacyManufacturerID") not in (None, 1552):   # 1552 = Apple (pantalla interna)
            key = (p.get("LegacyManufacturerID"), p.get("ProductID"), p.get("ProductName", "?"))
            if key not in seen:
                seen.add(key); print("%d\t%d\t%s" % key)
        for v in n.values(): walk(v)
    elif isinstance(n, list):
        for v in n: walk(v)
walk(nodes)
')

if [[ -z "$INFO" ]]; then
    echo "No encuentro ningún monitor externo. Conéctalo y vuelve a intentarlo."; exit 1
fi
echo "Monitores externos:"; echo "$INFO" | awk -F'\t' '{printf "  • %s (fabricante %d, producto %d)\n", $3, $1, $2}'

LINE=$(if [[ -n "$MATCH" ]]; then echo "$INFO" | awk -F'\t' -v m="$MATCH" '$3==m' | head -1; else echo "$INFO" | head -1; fi)
[[ -n "$LINE" ]] || { echo "No hay ningún monitor llamado «$MATCH»."; exit 1; }
VENDOR=$(echo "$LINE" | cut -f1); PRODUCT=$(echo "$LINE" | cut -f2); OLD=$(echo "$LINE" | cut -f3)

[[ $EUID -eq 0 ]] || { echo; echo "Para escribir el cambio hace falta sudo:"; echo "  sudo $0 \"$NEW_NAME\" ${MATCH:+\"$MATCH\"}"; exit 1; }

DIR="$OVR/DisplayVendorID-$(printf %x "$VENDOR")"
FILE="$DIR/DisplayProductID-$(printf %x "$PRODUCT")"
mkdir -p "$DIR"
cat > "$FILE" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- Creado por Conectado (renombrar-monitor.sh) -->
    <key>DisplayProductName</key>
    <string>$NEW_NAME</string>
    <key>DisplayVendorID</key>
    <integer>$VENDOR</integer>
    <key>DisplayProductID</key>
    <integer>$PRODUCT</integer>
</dict>
</plist>
PLIST
chmod 644 "$FILE"
echo
echo "«$OLD» se llamará «$NEW_NAME» en macOS."
echo "Archivo: $FILE"
echo "Desconecta y vuelve a conectar el monitor (o reinicia) para verlo."
