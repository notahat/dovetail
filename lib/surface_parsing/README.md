# surface_parsing

The parsing pieces both surface languages need in the same form. Each
surface's parser builds on it, so the two report errors the same way.

## What's here

- **`Parse`**: runs a parser over a whole query, and the error it gives.
- **`Lexical`**: the small pieces both languages read the same way, such as
  whitespace and a comma-separated list.

## What's not here

- No grammar or syntax trees. Keywords, quoted strings and the shape of a
  query differ between RA and SQL, so each surface keeps its own.
