# storage

Keeps the data on disk. It hands the rest of Dovetail tables and rows rather
than bytes.

## What's here

- **`Table`**: a stored table, with its rows and indexes. Start here.
- **`Engine`**: a thin layer over LMDB, for transactions and maps of byte
  strings.
- **`Row_codec`**: turns rows into bytes and back, with `Encoding` for each
  value.
- **`Index_codec`**: turns a row into an entry of an index.
- **`Format_version`**: the version of the stored format, so that data written
  in another is rejected rather than misread. Read it before changing a type
  that's stored.

## What's not here

- No errors worded for users, except for a failure in LMDB, such as a full
  database. A caller that needs "unknown table" in its own words checks first.
- No migrations from one stored format to another.
