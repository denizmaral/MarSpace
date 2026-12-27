#!/usr/bin/env bash
cd "$(dirname "$0")/.."
source ./script/setup.sh

out_file='./Sources/Common/cmdHelpGenerated.swift'

marspace_prefix="marspace"
____usage_prefix="  USAGE:"
_______or_prefix="     OR:"
____strip_prefix="  "

triple_quote='"""'

cat << EOF > $out_file
// FILE IS GENERATED FROM docs/marspace-*.adoc files
// TO REGENERATE THE FILE RUN generate.sh

EOF

for file in docs/marspace-*.adoc; do
    subcommand=$(basename "$file" | sed 's/^marspace-//' | sed 's/\.adoc$//' | sed 's/-/_/g')
    sed -n -E '/tag::synopsis/, /end::synopsis/ p' "$file" | \
        sed '1d' | \
        sed '$d' | \
        sed '/^$/ d' | \
        sed "1   s/^$marspace_prefix/$____usage_prefix/" | \
        sed "2,$ s/^$marspace_prefix/$_______or_prefix/" | \
        sed     "s/^$____strip_prefix//" | \
        sed "1 s/^/let ${subcommand}_help_generated = $triple_quote\n/" | \
        sed "\$ s/$/\n${triple_quote}/" | \
        sed '2,$ s/^/    /' >> $out_file
done

texts_file='./Sources/Common/cmdTextsGenerated.swift'
cat << EOF > $texts_file
// FILE IS GENERATED FROM docs/marspace-*.adoc files
// TO REGENERATE THE FILE RUN generate.sh

let cmdTextsGenerated: [String: CmdTexts] = [
EOF
for file in docs/marspace-*.adoc; do
    awk -v command="$(basename "$file" .adoc | sed 's/^marspace-//')" -v folder=docs -f script/cmd-texts.awk "$file" >> $texts_file
done
echo ']' >> $texts_file
