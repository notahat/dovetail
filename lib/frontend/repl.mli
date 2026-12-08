(** Read-eval-print loop driving the full query pipeline.

    [run] reads queries from a caller-supplied source, parses and lowers each
    one with the session's {!surface}, typechecks (adding SQL's own checks for a
    SQL plan), simplifies and translates the resulting plan, evaluates it inside
    a read transaction (or a write transaction when the plan writes), and
    pretty-prints the result to a caller-supplied formatter in the surface's
    style. Each query is independent: one that fails to parse, lower, typecheck
    or evaluate reports its errors and the loop continues.

    A query may span lines: while it is unfinished, as {!Multi_line} decides for
    the session's surface, [run] keeps reading with the [.. ] prompt. A SQL
    statement is unfinished until a line ends with [;]. When input ends part way
    through a query, [run] still runs what it has.

    The callback shape (rather than a hard-coded [stdin]/[stdout] pair) is
    deliberate: the binary in [bin/main.ml] passes adapters around standard
    streams, while tests pass list-backed and buffer-backed adapters to drive
    the loop in-process. *)

module Storage := Dovetail_storage

type surface = [ `Ra | `Sql ]
(** The surface language a session speaks. Chosen once at launch -- one surface
    per REPL run, with no per-line auto-detection or mode command. [`Ra] is the
    relational-algebra surface (prompt [> ]); [`Sql] the SQL surface (prompt
    [sql> ]). Both lower to the same logical plan. *)

(** What one call of [run]'s [read_line] gives: a line of input, without its
    line break; [Interrupted] when the user pressed Ctrl-C, abandoning what they
    were typing; or [End_of_input] when there is no more input. *)
type input = Line of string | Interrupted | End_of_input

val run :
  ?show_logical:bool ->
  ?show_physical:bool ->
  ?surface:surface ->
  ?record_query:(string -> unit) ->
  Storage.Engine.environment ->
  read_line:(prompt:string -> input) ->
  output:Format.formatter ->
  unit
(** [run environment ~read_line ~output] drives the loop until [read_line]
    returns [End_of_input]. Each read is given a prompt, the surface's or the
    continuation prompt, and [read_line] is responsible for showing it, so a
    line editor can redraw the prompt as the user edits. [output] is flushed
    before each query's first read.

    An empty or whitespace-only first line is skipped silently, as is
    [Interrupted], which also abandons a query that spans lines. When input ends
    partway through a query, the lines read so far are processed as the query,
    so its parse error is reported, and then the loop ends.

    A query that fails writes its errors to [output] and the loop continues. A
    parse error prints as [parse error: <detail>], followed by the line of the
    query holding it with a caret under where parsing stopped, in either
    surface. Any other error prints as one [error: <detail>] line. Typecheck
    reports every error it finds, so one query can print several such lines.
    Only [Failure] and typecheck errors are reported this way: any other
    exception means a broken invariant, and propagates out of [run]. Every
    response to a query, result or error, is followed by a blank line to set it
    apart from the next prompt.

    [?surface] selects which parser/lower pair processes each query; it defaults
    to [`Ra], matching the binary's no-flag default.

    [?record_query] is called with each query just before it is processed,
    whether or not it then succeeds: the whole query, with a query's lines
    joined by line breaks. Blank lines and abandoned queries aren't recorded.
    The binary uses it to keep one history entry per query; it defaults to doing
    nothing.

    When [?show_logical] is [true] (default [false]), the logical plan the
    surface lowers to is printed to [output] before typechecking. When
    [?show_physical] is [true] (default [false]), the physical plan chosen by
    [Plan.Translate.translate] is printed to [output] after translation. Both
    print before the query is evaluated; with both flags set they appear in the
    order they're made (logical first). [?show_physical] also prints the work
    the query did after its result, as [Execution.Work_counts.format] does. A
    query that fails has no counts.

    With either flag set, each part of the response goes under its own section
    title, with a blank line between parts. The titles are [== Logical plan ==],
    [== Physical plan ==], [== Result ==] and [== Work counts ==]. They're
    styled if {!Section_title.enable_styling} has been called on [output]. An
    error has no title of its own, but comes under [== Result ==] if reading the
    result's rows is what fails. With neither flag set, there are no section
    titles. Intended for the binary's [--show-logical] and [--show-physical]
    flags and for tests that want to assert on plan shape. *)
