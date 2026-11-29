(** Read-eval-print loop driving the full query pipeline.

    [run] reads lines from a caller-supplied source, parses and lowers each one
    with the session's {!surface}, typechecks and translates the resulting plan,
    evaluates it inside a read transaction (or a write transaction when the plan
    writes), and pretty-prints the result to a caller-supplied formatter in the
    surface's style. Each line is one independent query; the loop continues
    across both parse errors and evaluation failures, so a bad query doesn't
    take the whole session down.

    The callback shape (rather than a hard-coded [stdin]/[stdout] pair) is
    deliberate: the binary in [bin/main.ml] passes adapters around standard
    streams, while tests pass list-backed and buffer-backed adapters to drive
    the loop in-process. *)

module Storage := Dovetail_storage

type surface = [ `Ra | `Sql ]
(** The surface language a session speaks. Chosen once at launch -- one surface
    per REPL run, with no per-line auto-detection or mode command. [`Ra] is the
    relational-algebra surface (prompt [> ]); [`Sql] the SQL surface (prompt
    [sql> ]). Both lower to the same logical IR. *)

(** What one call of [run]'s [read_line] gives: a line of input, without its
    line break; [Interrupted] when the user pressed Ctrl-C, abandoning what they
    were typing; or [End_of_input] when there is no more input. *)
type input = Line of string | Interrupted | End_of_input

val run :
  ?show_logical:bool ->
  ?show_physical:bool ->
  ?surface:surface ->
  Storage.Engine.environment ->
  read_line:(prompt:string -> input) ->
  output:Format.formatter ->
  unit
(** [run environment ~read_line ~output] drives the loop until [read_line]
    returns [End_of_input]. [Interrupted] is skipped silently, like a blank
    line. Each read is given the surface's prompt, and [read_line] is
    responsible for showing it, so a line editor can redraw the prompt as the
    user edits. [output] is flushed before each read. Empty or whitespace-only
    lines are skipped silently; non-empty lines that fail to parse, or that fail
    during evaluation, produce an error to [output] and the loop continues. An
    error is one line, except that an RA parse error is followed by the input
    line, with a caret under where parsing failed. Every response to a non-empty
    line, result or error, is followed by a blank line to set it apart from the
    next prompt.

    [?surface] selects which parser/lower pair processes each line; it defaults
    to [`Ra], matching the binary's no-flag default.

    When [?show_logical] is [true] (default [false]), the logical plan the
    surface lowers to is printed to [output] before typechecking. When
    [?show_physical] is [true] (default [false]), the physical plan chosen by
    [Plan.Translate.translate] is printed to [output] after translation. Both
    print before the query is evaluated; with both flags set they appear in
    pipeline order (logical first). Intended for the binary's [--show-logical]
    and [--show-physical] flags and for tests that want to assert on plan shape.
*)
