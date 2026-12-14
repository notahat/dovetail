(** Doctest extractor and verifier for markdown files containing REPL sessions.

    A fenced code block (triple-backtick) is treated as a REPL session if and
    only if its first non-blank line starts with a REPL prompt: [> ] for the
    relational-algebra surface, [sql> ] for the SQL surface. The prompt names
    the surface the whole session runs on. Inside a session, every line starting
    with the session's prompt is a query. Lines straight after it that start
    with the continuation prompt [.. ] are more lines of the same query, as the
    REPL shows a query that spans lines. The lines that follow (up to the next
    prompt or the end of the block) are the expected rendered output of that
    query.

    Fenced blocks that don't start with a prompt -- shell snippets, OCaml code,
    ASCII diagrams -- pass through untouched. The convention is unambiguous
    against Dovetail query syntax: no real query line ever begins with a prompt,
    so a leading prompt reliably marks a REPL session.

    Verification runs the extracted queries through {!Repl.run} against a
    caller-supplied environment, splits the captured output back into one
    segment per query, and compares each segment to its documented expected
    output. The comparison ignores a single trailing newline on either side (the
    formatter emits one; copy-pasting into markdown doesn't always preserve it).

    A line in expected output consisting of just [...] (after stripping
    surrounding whitespace) is a truncation marker. When the last non-blank line
    of expected output is the marker, the comparator only checks that actual
    output begins with the lines preceding the marker -- anything that follows
    in actual is accepted. This lets the doc show the first few rows of a long
    table without committing to verify the whole thing.

    A UUID a table generates is different on every run, so UUIDs are compared by
    where they repeat within one query's output, not by what they are. A doc
    that shows the same UUID twice where the output has two different ones still
    fails.

    Inline code in prose that is a whole pipeline, such as [`users | type`], is
    an inline query. It has no expected output, and may name tables a session
    never creates, so it is only checked for its syntax, by its caller. *)

module Frontend = Dovetail_frontend
module Surface_ra = Dovetail_surface_ra

type query = { source : string; expected_output : string }

type session = {
  block_starts_at_line : int;
  surface : [ `Ra | `Sql ];
  queries : query list;
}

type error = {
  block_starts_at_line : int;
  query : query;
  actual_output : string;
}

(* === Markdown parsing === *)

let fence_marker = "```"

(** The prompt that opens each query line of a session, per surface. Matches
    what {!Frontend.Repl} prints, so a pasted transcript doctests verbatim. *)
let prompt_marker_for = function `Ra -> "> " | `Sql -> "sql> "

(** The prompt before each line after the first of a query that spans lines,
    matching what {!Frontend.Repl} prints. *)
let continuation_marker = ".. "

(** [starts_with prefix string] is [true] when [string] begins with [prefix]. *)
let starts_with prefix string =
  let prefix_length = String.length prefix in
  String.length string >= prefix_length
  && String.sub string 0 prefix_length = prefix

(** Markdown fence lines start with three (or more) backticks; the rest of the
    line is the optional language tag and is ignored here. *)
let is_fence line = starts_with fence_marker line

(** The convention: a block is a session iff its first non-blank line opens with
    a REPL prompt, and the prompt names the surface the session runs on. Returns
    [None] for non-session blocks. No prompt is a prefix of another, so the
    order they're checked in doesn't matter. *)
let surface_of_block lines =
  match List.find_opt (fun line -> String.trim line <> "") lines with
  | None -> None
  | Some line ->
      List.find_opt
        (fun surface -> starts_with (prompt_marker_for surface) line)
        [ `Sql; `Ra ]

type pending_query = { source : string; output_lines_reversed : string list }
(** A query whose expected-output lines are still being accumulated. The lines
    are stored in reverse order; the fold reverses them at completion time. *)

(** Close out [pending] (if any) by reversing its output lines and prepending
    the finished {!query} to [queries]. *)
let finish_pending_query pending queries =
  match pending with
  | None -> queries
  | Some { source; output_lines_reversed } ->
      let expected_output =
        if output_lines_reversed = [] then ""
        else String.concat "\n" (List.rev output_lines_reversed) ^ "\n"
      in
      { source; expected_output } :: queries

(** [line] with [prefix], which it starts with, removed. *)
let remove_prefix prefix line =
  let prefix_length = String.length prefix in
  String.sub line prefix_length (String.length line - prefix_length)

(** Walk a session's body lines, collecting [(source, expected_output)] pairs.
    Lines before the first [prompt_marker] are dropped; once a prompt is seen,
    [continuation_marker] lines straight after it join the query's source,
    separated by line breaks, and later lines accumulate as that query's
    expected output until the next prompt or end of block. *)
let parse_session_lines ~prompt_marker lines =
  let process_line (pending, queries) line =
    if starts_with prompt_marker line then
      ( Some
          {
            source = remove_prefix prompt_marker line;
            output_lines_reversed = [];
          },
        finish_pending_query pending queries )
    else
      match pending with
      | None -> (None, queries)
      | Some { source; output_lines_reversed = [] }
        when starts_with continuation_marker line ->
          ( Some
              {
                source = source ^ "\n" ^ remove_prefix continuation_marker line;
                output_lines_reversed = [];
              },
            queries )
      | Some { source; output_lines_reversed } ->
          ( Some
              { source; output_lines_reversed = line :: output_lines_reversed },
            queries )
  in
  let final_pending, queries = List.fold_left process_line (None, []) lines in
  List.rev (finish_pending_query final_pending queries)

(** Split [text] into lines, preserving a trailing empty when [text] ends with a
    newline (so line numbering matches the source file). *)
let split_lines text = String.split_on_char '\n' text

(** Where the line-by-line walk is in its alternation between prose and fenced
    blocks. [Inside_block] carries the source line at which the opening fence
    appeared (so the session can report it) and the accumulated body lines in
    reverse order. *)
type extractor_state =
  | Outside
  | Inside_block of { block_starts_at_line : int; lines_reversed : string list }

(** Close out the current block: if its body opens with a prompt, parse it as a
    session on the prompt's surface and prepend; either way, return to
    [Outside]. *)
let close_block ~block_starts_at_line ~lines_reversed sessions =
  let body = List.rev lines_reversed in
  match surface_of_block body with
  | None -> sessions
  | Some surface ->
      let queries =
        parse_session_lines ~prompt_marker:(prompt_marker_for surface) body
      in
      { block_starts_at_line; surface; queries } :: sessions

(** Walk [markdown] line by line, alternating in/out of fenced blocks. On each
    block close, if its body opens with a prompt, parse it as a session.
    Unterminated final blocks are silently dropped -- mirroring markdown
    rendering, which would do the same. *)
let extract_sessions markdown =
  let process_line (state, sessions) (line_index, line) =
    let line_number = line_index + 1 in
    match (is_fence line, state) with
    | true, Outside ->
        ( Inside_block
            { block_starts_at_line = line_number; lines_reversed = [] },
          sessions )
    | true, Inside_block { block_starts_at_line; lines_reversed } ->
        (Outside, close_block ~block_starts_at_line ~lines_reversed sessions)
    | false, Outside -> (Outside, sessions)
    | false, Inside_block { block_starts_at_line; lines_reversed } ->
        ( Inside_block
            { block_starts_at_line; lines_reversed = line :: lines_reversed },
          sessions )
  in
  let numbered_lines =
    List.mapi (fun index line -> (index, line)) (split_lines markdown)
  in
  let _final_state, sessions =
    List.fold_left process_line (Outside, []) numbered_lines
  in
  List.rev sessions

(* === Verification === *)

(** Feed every query of [session] into {!Repl.run} on the session's surface
    against [environment], a line at a time, capturing all formatter output into
    a single string. *)
let capture_repl_output environment session =
  let lines =
    List.concat_map
      (fun (query : query) -> String.split_on_char '\n' query.source)
      session.queries
  in
  Test_helpers.with_captured_formatter @@ fun formatter ->
  Frontend.Repl.run
    ~surface:(session.surface :> Frontend.Repl.surface)
    environment
    ~read_line:(Test_helpers.read_line_from_list ~output:formatter lines)
    ~output:formatter

(** [find_substring needle haystack ~from] returns the smallest index [>= from]
    at which [needle] occurs in [haystack], or [None]. Used by {!split_outputs}
    -- [String] doesn't expose a multi-character search and the split shape is
    cleaner against an index helper than against a hand-rolled scanner. *)
let find_substring needle haystack ~from =
  let needle_length = String.length needle in
  let haystack_length = String.length haystack in
  let rec scan position =
    if position + needle_length > haystack_length then None
    else if String.sub haystack position needle_length = needle then
      Some position
    else scan (position + 1)
  in
  scan from

(** Split [body] on every occurrence of [separator]. The result has one more
    element than the number of separator occurrences; empty segments at the
    boundaries are preserved. *)
let split_on_substring ~separator body =
  let separator_length = String.length separator in
  let body_length = String.length body in
  let rec collect start =
    match find_substring separator body ~from:start with
    | None -> [ String.sub body start (body_length - start) ]
    | Some position ->
        String.sub body start (position - start)
        :: collect (position + separator_length)
  in
  collect 0

(** Split a captured REPL stream into one segment per query.

    The stream looks like:

    {v
    > <output of query 1>
    > <output of query 2>
    ...
    > <output of query N>
    >
    v}

    The first prompt has no preceding newline; every later prompt does. The
    final prompt comes from the EOF read and has nothing after it. So stripping
    the leading [prompt_marker] and splitting on [{"\n" ^ prompt_marker}] yields
    N+1 chunks, the last of which is empty -- and that trailing empty is
    dropped. A query that spans lines makes the REPL print a
    [continuation_marker] for each line after its first, straight after its
    prompt, so those are stripped from the start of each chunk. *)
let split_outputs ~prompt_marker captured =
  let prompt_length = String.length prompt_marker in
  if
    String.length captured < prompt_length
    || String.sub captured 0 prompt_length <> prompt_marker
  then
    failwith
      (Printf.sprintf
         "doctest: captured REPL output did not start with a prompt: %S"
         captured);
  let body =
    String.sub captured prompt_length (String.length captured - prompt_length)
  in
  let separator = "\n" ^ prompt_marker in
  let segments =
    match List.rev (split_on_substring ~separator body) with
    | "" :: rest -> List.rev rest
    | segments -> List.rev segments
  in
  let rec remove_continuation_markers segment =
    if starts_with continuation_marker segment then
      remove_continuation_markers (remove_prefix continuation_marker segment)
    else segment
  in
  List.map remove_continuation_markers segments

let truncation_marker = "..."

(** Detect a trailing truncation marker line in [expected]. Returns the prefix
    of [expected] up to (but excluding) the marker line if the marker is
    present, otherwise [None]. Whitespace-only lines after the marker are
    ignored when locating it; the marker itself must be on its own line. *)
let split_truncation_marker expected =
  let lines = String.split_on_char '\n' expected in
  let rec find_marker reversed_remaining =
    match reversed_remaining with
    | [] -> None
    | line :: rest when String.trim line = "" -> find_marker rest
    | line :: rest when String.trim line = truncation_marker -> Some rest
    | _ -> None
  in
  match find_marker (List.rev lines) with
  | None -> None
  | Some reversed_prefix_lines ->
      let prefix_lines = List.rev reversed_prefix_lines in
      let prefix = String.concat "\n" prefix_lines in
      let prefix_with_newline = if prefix = "" then "" else prefix ^ "\n" in
      Some prefix_with_newline

(** Compare actual REPL output to documented expected output.

    With no truncation marker: byte-for-byte equality after collapsing a single
    trailing newline on either side.

    With a trailing [...] marker: actual need only begin with the lines
    preceding the marker.

    Either way, UUIDs match if they repeat in the same places. *)
let outputs_match actual expected =
  let actual = Test_helpers.number_uuids actual in
  let expected = Test_helpers.number_uuids expected in
  match split_truncation_marker expected with
  | Some prefix -> starts_with prefix actual
  | None ->
      let strip_trailing_newline text =
        let length = String.length text in
        if length > 0 && text.[length - 1] = '\n' then
          String.sub text 0 (length - 1)
        else text
      in
      strip_trailing_newline actual = strip_trailing_newline expected

(** Run one session and return the first mismatch, if any. *)
let verify_session environment session =
  let prompt_marker = prompt_marker_for session.surface in
  let actual_outputs =
    split_outputs ~prompt_marker (capture_repl_output environment session)
  in
  let actual_count = List.length actual_outputs in
  let query_count = List.length session.queries in
  if actual_count <> query_count then
    failwith
      (Printf.sprintf
         "doctest: query count (%d) and captured output count (%d) disagree"
         query_count actual_count);
  let rec loop queries actuals =
    match (queries, actuals) with
    | [], [] -> Ok ()
    | query :: query_rest, actual :: actual_rest ->
        if outputs_match actual query.expected_output then
          loop query_rest actual_rest
        else
          Error
            {
              block_starts_at_line = session.block_starts_at_line;
              query;
              actual_output = actual;
            }
    | _ -> assert false
  in
  loop session.queries actual_outputs

let verify_sessions environment sessions =
  let rec loop = function
    | [] -> Ok ()
    | session :: rest -> (
        match verify_session environment session with
        | Ok () -> loop rest
        | Error error -> Error error)
  in
  loop sessions

let read_file path = In_channel.with_open_text path In_channel.input_all

(** Every markdown file in [directory] and the folders below it, as paths that
    start with [directory], sorted. *)
let rec markdown_files_under directory =
  Sys.readdir directory |> Array.to_list
  |> List.map (Filename.concat directory)
  |> List.concat_map (fun path ->
      if Sys.is_directory path then markdown_files_under path
      else if Filename.check_suffix path ".md" then [ path ]
      else [])
  |> List.sort String.compare

let verify_file environment ~markdown_path =
  let markdown = read_file markdown_path in
  let sessions = extract_sessions markdown in
  verify_sessions environment sessions

let format_error ~markdown_path error =
  Printf.sprintf
    "%s: doctest mismatch in block starting at line %d\n\
     query: %s\n\
     --- expected ---\n\
     %s--- actual ---\n\
     %s"
    markdown_path error.block_starts_at_line error.query.source
    error.query.expected_output error.actual_output

(* === Inline queries === *)

type inline_query = { starts_at_line : int; source : string }
(** An RA pipeline written as inline code in prose, such as [`users | type`],
    with the line its span starts on. *)

(** [markdown]'s paragraphs outside fenced blocks, each as the line it starts on
    and its lines joined by line breaks. A blank line ends a paragraph, and
    inline code never runs past one. *)
let paragraphs markdown =
  let finish current paragraphs =
    match current with
    | None -> paragraphs
    | Some (starts_at_line, lines_reversed) ->
        (starts_at_line, String.concat "\n" (List.rev lines_reversed))
        :: paragraphs
  in
  let process_line (is_in_fence, current, paragraphs) (line_index, line) =
    if is_fence line then (not is_in_fence, None, finish current paragraphs)
    else if is_in_fence then (true, None, paragraphs)
    else if String.trim line = "" then (false, None, finish current paragraphs)
    else
      match current with
      | None -> (false, Some (line_index + 1, [ line ]), paragraphs)
      | Some (starts_at_line, lines_reversed) ->
          (false, Some (starts_at_line, line :: lines_reversed), paragraphs)
  in
  let numbered_lines =
    List.mapi (fun index line -> (index, line)) (split_lines markdown)
  in
  let _is_in_fence, current, paragraphs =
    List.fold_left process_line (false, None, []) numbered_lines
  in
  List.rev (finish current paragraphs)

(** How many backticks in a row start at [position] in [text]. *)
let backtick_run_length text position =
  let rec count length =
    if position + length < String.length text && text.[position + length] = '`'
    then count (length + 1)
    else length
  in
  count 0

(** Where the next run of exactly [length] backticks starts in [text], at or
    after [from], or [None]. A longer or shorter run doesn't close a span. *)
let find_closing_run text ~from ~length =
  let rec scan position =
    if position >= String.length text then None
    else if text.[position] <> '`' then scan (position + 1)
    else
      let run_length = backtick_run_length text position in
      if run_length = length then Some position else scan (position + run_length)
  in
  scan from

(** [text]'s inline code spans, each as the offset it starts at and its
    contents. As in CommonMark, a span opened by a run of backticks ends at the
    next run of the same length, and a run with no match is plain text. *)
let code_spans text =
  let rec scan position =
    if position >= String.length text then []
    else if text.[position] <> '`' then scan (position + 1)
    else
      let length = backtick_run_length text position in
      let contents_start = position + length in
      match find_closing_run text ~from:contents_start ~length with
      | None -> scan contents_start
      | Some closing ->
          (position, String.sub text contents_start (closing - contents_start))
          :: scan (closing + length)
  in
  scan 0

(** [contents] of a code span as one line, read as CommonMark renders it: a line
    break becomes a space, and surrounding spaces are dropped. *)
let span_source contents =
  String.trim
    (String.map (fun char -> if char = '\n' then ' ' else char) contents)

(** Whether [source] is a whole pipeline: it has a [|] with spaces around it,
    and no [...] or […] standing for a part left out. *)
let is_whole_pipeline source =
  let contains needle = find_substring needle source ~from:0 <> None in
  contains " | " && (not (contains "...")) && not (contains "\u{2026}")

(** The number of line breaks in [text] before [offset]. *)
let line_breaks_before text offset =
  String.fold_left
    (fun count char -> if char = '\n' then count + 1 else count)
    0 (String.sub text 0 offset)

(** [markdown]'s inline queries, in order: every inline code span outside a
    fenced block that is a whole pipeline. Inline code is otherwise mostly
    names, such as [`project`], which this leaves out. *)
let extract_inline_queries markdown =
  List.concat_map
    (fun (starts_at_line, text) ->
      List.filter_map
        (fun (offset, contents) ->
          let source = span_source contents in
          if is_whole_pipeline source then
            Some
              {
                starts_at_line = starts_at_line + line_breaks_before text offset;
                source;
              }
          else None)
        (code_spans text))
    (paragraphs markdown)

(** Whether [inline_query]'s source is valid RA: it parses, and lowers to a
    plan. Lowering needs no tables, so this passes a query that names a table or
    attribute that doesn't exist. The error is what the REPL would print:
    [parse error: <message>], or the lowering error. *)
let check_inline_query inline_query =
  match Surface_ra.Parser.parse inline_query.source with
  | Error { message; offset = _ } -> Error ("parse error: " ^ message)
  | Ok ast -> (
      match Surface_ra.Lower.lower ast with
      | _plan -> Ok ()
      | exception Failure message -> Error message)
