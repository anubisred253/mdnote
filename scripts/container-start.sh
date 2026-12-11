#!/bin/sh
set -eu

umask 077
/app/bin/mdnote eval 'MDNote.Release.migrate()'
exec /app/bin/mdnote start
