#!/bin/bash
# Copies the shared word lists into the library. Run after core/fixtures/words.json changes.
cd "$(dirname "$0")/.."
{ echo '// Made by support/lexicon.sh from core/fixtures/words.json. Do not edit.'
  echo 'let lexiconJSON = #"""'; cat ../core/fixtures/words.json; echo; echo '"""#'; } > Sources/GroveCore/LexiconData.swift
