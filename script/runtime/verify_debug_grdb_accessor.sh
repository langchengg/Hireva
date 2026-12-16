#!/bin/bash
set -euo pipefail
export LC_ALL=C

# Swift -Onone can mark the generated getter as no_dead_strip. For a fresh
# debug build only, inspect its SwiftPM link inputs for actual references.
# A direct call and taking the address both require an undefined symbol in
# another object. An inlined resource lookup would carry the bundle marker.
products="${1%/}"
[[ "$products" == /* && -d "$products" ]]
list="$products/Hireva.product/Objects.LinkFileList"
accessor="$products/GRDB.build/resource_bundle_accessor.swift.o"
getter='_$sSo8NSBundleC4GRDBE6moduleABvgZ'
[[ -s "$list" && -s "$accessor" && -f "$products/Hireva" ]]
accessor_count=0
objects=()
while IFS= read -r object || [[ -n "$object" ]]; do
    if [[ "$object" != "$products/"*.o || ! -f "$object" || -L "$object" ]]; then
        echo "Invalid SwiftPM link input for $products: $object" >&2
        exit 1
    fi
    if [[ "$object" == "$accessor" ]]; then
        ((accessor_count += 1))
    else
        objects+=("$object")
    fi
done < "$list"
[[ "$accessor_count" == 1 && ${#objects[@]} -gt 0 ]]
/usr/bin/nm -jU "$accessor" | /usr/bin/grep -Fx "$getter" >/dev/null
/usr/bin/nm -jU "$products/Hireva" | /usr/bin/grep -Fx "$getter" >/dev/null
/usr/bin/strings -a "$accessor" | /usr/bin/grep -F 'GRDB_GRDB.bundle' >/dev/null
/usr/bin/nm -ju "${objects[@]}" | /usr/bin/awk '/C4GRDBE6module/ { found = 1 } END { exit found }'
/usr/bin/strings -a "${objects[@]}" | /usr/bin/awk '/GRDB_GRDB\.bundle/ { found = 1 } END { exit found }'
