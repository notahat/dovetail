# String and bool keys

**What's better when it's done:** any required attribute can be a table's key,
whatever its type.

Today only an `int64` or `uuid` can be, which is a rule users have to learn and
the data model has no reason for. Keys of several attributes are the slice after
this one.

## What the user sees

A table can be keyed by a string:

```
> [{code: string, name: string}] key {code} | create countries
> {code, name}[("nz", "New Zealand"), ("au", "Australia")] | insert into: countries
> countries
{code, name}[
  ("au", "Australia"),
  ("nz", "New Zealand")
] key {code}
```

Rows come back in key order, as they do now. For strings that's the order of
their bytes, so `"Z"` comes before `"a"`.

A restrict on the key looks the row up directly, and a join on it can too, on
both surfaces.

`create`'s error `only an int64 or uuid key is supported` goes. An optional key,
and a key of several attributes, are still errors.

One error is new, since LMDB limits a key to 511 bytes:

```
error: insert: into "countries": key "code" is too long; a string key can be at most 509 bytes
```

## The decisions

### 1. How a string key is stored

**Its bytes, then a terminator of two zero bytes.** A zero byte inside the string
is written as zero then 255, so it can't be mistaken for the terminator, and
strings still sort by their bytes.

The terminator does two jobs:

- LMDB doesn't allow an empty key, and `""` is a reasonable string. With a
  terminator, no key is ever empty.
- The next slice puts several values in one key, and has to know where each one
  ends.

Ruled out: the string's bytes alone. That's simpler, but the empty string would
need a special case, and the next slice would change the encoding again.

A `bool` is one byte, 0 or 1, so `false` sorts first.

### 2. A key that's too long is an error

**The insert fails, and writes nothing.** The two bytes missing from LMDB's 511
are the terminator. A string with zero bytes in it reaches the limit sooner, but
that's too rare to put in the message.

Looking up a string that's too long finds no row, since no such row can exist.

Ruled out: storing a hash of a long string. Rows would no longer be in key
order, and range scans will need that.

### 3. The stored format's version stays the same

**Existing databases keep working.** `int64` and `uuid` keys are stored as they
are now, and no existing table has any other kind of key.

An older Dovetail that opens a database with a string key would crash when it
reads that table. That seems fine while Pete is the only user.

### 4. `Marshal` stays

Pete decided to leave the encoding of rows alone. It's a separate change.

## Concepts and names

Nothing new, and one rule fewer: a key's type no longer matters, only that it
isn't optional.

## Ownership

- **`Encoding`** (storage) encodes and decodes the two new types.
- **`Row_codec`** (storage) chooses the encoding for a key's type.
- **`Table`** (storage) reports a key that's too long.
- **`New_table_check`** and **`Typecheck_error`** (plan) lose the error for an
  unsupported type.
- **`Translate`** (plan) and **`Eval_key_lookup_join`** (execution) stop
  checking a key's type.
- **`Row_writer`** (execution) words the error for a key that's too long.

## Types that cross a library boundary

- `Table.insert` returns `` `Key_too_long `` as well as `` `Duplicate_key ``.
- `Typecheck_error.Create_table_unsupported_key_kind` goes.

## Docs that will change

The README's limits, the tutorial's description of keys, the data model's "Where
Dovetail differs today", the atlas, the storage README, the rough edge about
composite keys, and the index roadmap.

## The bets

1. **Encoded strings sort the same as the strings themselves,** including empty
   strings, strings with zero bytes, and one string that starts another. Step 1
   tests this. If it's wrong, the encoding changes before anything uses it.
2. **LMDB finds nothing for a key that's too long,** rather than failing. Step 2
   tests this. If it fails, `Table` checks the length before a lookup too.
3. **Nothing else assumes a key is an `int64` or `uuid`.** I've found every place
   that names those types. Step 3 tests lookups and joins from both surfaces.

## The steps

1. Storage can hold `string` and `bool` keys. Users can't create such a table
   yet. Tests bet 1.
2. Storage reports a key that's too long, and `insert` and `create` turn that
   into an error. Tests bet 2.
3. `create` accepts any required key, and lookups and joins use it. The docs
   change here.

Then the review and retrospective, as the process describes.

## Notes for the retrospective

- For the index roadmap: Pete expects to want a better sort order for strings
  than their bytes, especially once there are other indexes. That could be a
  comparison function given to LMDB, or an encoding whose bytes already sort in
  the wanted order.
- A table name that's too long gives LMDB's own error, `MDB_BAD_VALSIZE`. That's
  older than this slice, and could be a rough edge.
- A join uses a key only when its condition qualifies the key's name, as in
  `countries.code`. With a bare `code` it's a hash join, with the same result.
  That's older than this slice, but bare names are more likely now that keys can
  have names other than `id`.

## Findings from the review

Pete has agreed these dispositions.

1. **Errors don't escape a quote or backslash in a string.** A repeated key
   gives this, though `row_writer.mli` says the key is shown as RA writes it:

       error: insert: into "countries": row with key "a"b\c" already exists

   `Scalar.format` leaves strings unescaped, so printed plans do the same. It's
   older than this slice, but string keys make it easy to hit. *Fix now:* escape
   strings in `Scalar.format`, and have the RA printer use it instead of
   escaping them itself.
2. **The rule for changing the format version contradicts this slice.** It says
   any change to the key encoding needs a new version, and this slice's reason
   for keeping the old one is only in this sketch. *Fix now:* say in
   `format_version.mli` that a new kind of key doesn't need one, and why.
3. **Three docs give a repeated key as the only way a write can fail:**
   `eval_insert.mli`, `eval_create_table.mli` and `flow-spine.md`. *Fix now.*
4. **No test joins on a `bool` key.** It works in the binary. *Fix now.*
5. **The SQL join test only checks the plan,** and its query matches no rows.
   *Fix now:* join on something that matches, and check the result.
6. **LMDB's key limit is written into `Engine`,** though the binding can report
   it. *Fix now:* keep the constant, since it needs no open database, and add a
   test that it matches what LMDB reports.
7. **Two small slips:** a line in the atlas is too long, and a lookup test is
   listed under `insert`. *Fix now.*
8. **A table name that's too long gives LMDB's raw error.** *Rough edge:* it's
   older than this slice.
9. **A join on a key's bare name doesn't use the key.** It reads the whole table
   instead, with the same result. *Backlog,* to do soon: Pete and Claude both
   think it's the weakest part of what was built. It needs `Translate` to work out
   which side a bare name belongs to, and tests of its own.

       cities | join countries, on: country = code
10. **A long relation literal with a key is slow to check,** since `Repeats`
    compares every pair of rows: 0.75 seconds for 8,000 rows, and four times
    that for twice as many. Without a key, 100,000 rows take half a second.
    Found while timing the fix for 1, and older than this slice. *Rough edge.*
