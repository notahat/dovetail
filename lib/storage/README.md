# storage

Keeps the data on disk. Storage owns the LMDB environment, the catalog of
table declarations, and the byte encoding of keys and rows, and it hands the
rest of Dovetail tables and rows rather than bytes.

## What's here

- **`Engine`**: a thin layer over LMDB. Environments, read and write
  transactions scoped to a callback, and named maps of byte strings.
- **`Table`**: a stored table, meaning its catalog entry and the subDBs
  holding its rows and its indexes. It's the only code that reads or writes
  any of them, so they always agree. Start here.
- **`Encoding`** and **`Row_codec`**: turning keys and rows into bytes and
  back. Keys encode so that comparing their bytes compares their values.
- **`Index_codec`**: turning an attribute's value and a row's key into an
  entry of an index.
- **`Format_version`**: the version of the on-disk format each environment
  records, so data written in another format is rejected rather than misread.

## What's not here

- No errors worded for users, except an LMDB failure such as a full
  database, which reaches the REPL as an `Engine.with_transaction:` error. A
  caller that needs "unknown table" in its own words checks first.
- No optional attributes in a key, no index on more than one attribute
  besides the key's, and no migrations. Declarations and row values are stored
  with OCaml's `Marshal` for now, so the format is tied to the OCaml
  version, and any change to a stored type needs a new `Format_version`.

## Where it sits

Uses `core`, the `lmdb` package, and `uuidm` for UUIDs. Used by `execution`,
which reads and writes rows through `Table`; by `frontend`, which reads the catalog into the
schema that planning checks against; and by the executable (`bin/main.ml`), which
opens the environment. For what each library may depend on, and why, see
[`docs/map/layering.md`](../../docs/map/layering.md).
