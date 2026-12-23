# Keys of several attributes

**What's better when it's done:** a table's key can be several attributes
together, so a table such as `loans` can say that a member borrows a book once.

The syntax is already there, and a relation literal can already have such a key.
Only `create` refuses it:

    [{book_id: int64, member_id: int64}] key {book_id, member_id} | create loans

## What the user sees

- **`create` accepts a key of several attributes,** of any mix of types. None can
  be optional, as now. One of them can be generated.
- **`insert` refuses a row only when every key attribute matches** a stored row.
- **A repeated key is reported by name,** as a relation literal already does it:

      insert: into "loans": row with book_id = 1, member_id = 2 already exists

  A key of one attribute changes to match, so `row with key 1 already exists`
  becomes `row with id = 1 already exists`.
- **A key that's too long** names its attributes. The limit is on the whole key,
  so two strings share it:

      insert: into "places": key "country", "city" is too long; a key can take up at most 511 bytes when stored

- **A restrict that gives every key attribute a value is a key lookup.** The order
  they're written in doesn't matter. `--show-physical` shows the values by name:

      Key_lookup(loans, book_id=1, member_id=2)

  A key of one attribute changes to match: `Key_lookup(users, id=1)` rather than
  `Key_lookup(users, key=1)`.

## The decisions

1. **Rows are stored by their key values in the order the key is written,** one
   encoded value after another. So all of a book's loans sit together under
   `key {book_id, member_id}`, and a later prefix lookup can find them without
   reading the rest. The order never changes a result or an error, only which
   lookups can be fast.

   Ruled out: storing them in the order of the table's attributes. Choosing which
   lookups are fast would then mean reordering the table.
2. **A restrict on only some of the key still reads the whole table.** Using the
   first part of a key needs a range scan, which is the next thing on the index
   roadmap.
3. **A join doesn't look rows up by a key of several attributes.** It uses a hash
   join on one of them and filters the rest, which gives the right rows. The
   common joins go from `loans` to `books` or `members`, and those look up a key of
   one attribute. A join on the whole key can come later if it's wanted.

## Concepts and names

Nothing new for a user. In the code, "a key" becomes a list of values, in key
order, where it was one value.

## Ownership

- `Encoding` (storage) reads one value from the front of the bytes and says where
  the next starts. Today each decoder expects to be given exactly one value.
- `Row_codec` (storage) joins the encoded values into a key, and splits them.
- `Translate` (plan) collects a value for each key attribute.
- `Row_writer` (execution) words the errors.

## Types that cross a library boundary

- `Storage.Table.lookup` takes a list of values in key order, not one value.
- `Physical.Key_lookup` holds each key attribute's name with its value.
- `Storage.Table.max_string_key_length` goes, replaced by the limit on a whole
  key.
- `Typecheck_error.Create_table_composite_key` goes.

## Docs that will change

`tutorial.md` (`loans` is keyed by `book_id` alone), the data model's list of
differences, the index roadmap, the atlas, storage's README, and the rough edge
about this.

## The bets

1. **Encoded values put one after another still sort and split correctly.** The
   string encoding was given a terminator for this. If it's wrong, two different
   keys could be stored as the same bytes, so step 1 tests awkward strings next to
   each other, in both positions.
2. **Tables that exist now read as before,** so the format version stays. A key of
   one attribute has the same bytes as today.
3. **Nothing outside storage, `Translate` and `Row_writer` assumes a key of one
   attribute.** If something does, such as joins, it would show as a wrong plan
   or a failed `assert`.

## The steps

1. **Store them:** encoding, `create`, `insert` and both errors. Queries work, by
   reading the whole table.
2. **Look them up:** a restrict on every key attribute becomes a `Key_lookup`.
3. **Update the tutorial and the other docs.** The map changes in the steps that
   change the code.

Then the review and retrospective, as the process describes.

## Notes for the retrospective

- The data model says "A key's attributes are a set, so their order means
  nothing." Pete agreed to change it to: "A key's attributes are a set, so their
  order never changes a result or an error. A table does store its rows in the
  order the key is written, which decides which lookups can be fast."
- Pete: a change like this cuts across many layers, so many things change
  together. Should we do anything differently for this sort of change?
- The wording first agreed for a key that's too long, "a key can be at most 511
  bytes", wasn't true of a string of 510 bytes, since each string takes two more
  when stored.
- Pete: abbreviations that are part of the language or its libraries, such as
  `snd`, are fine. The naming convention lists some exceptions, but doesn't say
  this in general.
