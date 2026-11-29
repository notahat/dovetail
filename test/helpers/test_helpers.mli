(** Shared test fixtures and helpers.

    Covers five overlapping concerns:

    - Scope-bound resources ({!with_temp_directory}, {!with_environment},
      {!with_fixture_environment}) in the {!Fun.protect} style, guaranteeing
      cleanup whether the body returns normally or raises.
    - Output and input capture ({!with_captured_formatter},
      {!read_line_from_list}) for tests that exercise [Repl.run] or any other
      formatter-driven code.
    - Fixture-row constants matching what {!Fixture.populate_if_empty} writes,
      for tests that need to compare query results against a single shared
      expectation.
    - [Expression.t] constructors ({!expression_column}, {!expression_compare},
      …) that read close to the expression's source form at the call site.
    - Pipeline-integration helpers ({!with_query_result}, {!with_query_failure})
      that run a query through parse / lower / typecheck / translate / eval, so
      end-to-end tests don't have to restate the boilerplate.

    Tests usually [open Test_helpers]. Opening it brings these helpers and
    {!Fixture} into scope, but not the libraries the helpers are written
    against: a test that names [Storage], [Plan] or a [core] module declares
    that itself. *)

open Dovetail_core
module Storage := Dovetail_storage
module Plan := Dovetail_plan
module Surface_ra := Dovetail_surface_ra

module Fixture = Fixture
(** The low-level fixture seeder, re-exported so callers that
    [open Test_helpers] can write [Fixture.populate_if_empty]. This module is
    the library's main module, so its siblings are reachable from outside only
    through re-exports like this one. *)

(** {1 Scope-bound resources} *)

val with_temp_directory : (string -> 'a) -> 'a
(** [with_temp_directory body] creates a fresh, uniquely-named temp directory,
    runs [body] with its path, and removes the directory on exit. The directory
    name includes the pid and a random number so concurrent test runs don't
    collide.

    Cleanup is unconditional: it runs whether [body] returns normally or raises,
    via {!Fun.protect}. *)

val with_environment : string -> (Storage.Engine.environment -> 'a) -> 'a
(** [with_environment path body] opens an LMDB environment at [path], runs
    [body environment], and closes the environment on exit. *)

val with_fixture_environment : (Storage.Engine.environment -> 'a) -> 'a
(** [with_fixture_environment body] creates a temp directory, opens an LMDB
    environment in it, populates the standard fixture, runs [body environment],
    and tears everything down on exit. Composes {!with_temp_directory},
    {!with_environment}, and {!Fixture.populate_if_empty}: the shape every
    integration test that touches storage and expects fixture data starts with.
*)

val with_demo_seeded_environment : (Storage.Engine.environment -> 'a) -> 'a
(** [with_demo_seeded_environment body] creates a temp directory, opens an LMDB
    environment in it, seeds the demo tables through the surface DDL/DML path
    via [Demo_data.run], runs [body environment], and tears everything down on
    exit. Mirrors {!with_fixture_environment} but exercises the documentation
    doctests through the same path users hit at the REPL with [--demo-data], so
    a DDL or DML regression shows up in the doctest suite immediately. *)

(** {1 Output and input capture} *)

val with_captured_formatter : (Format.formatter -> 'a) -> string
(** [with_captured_formatter write_to_formatter] runs [write_to_formatter]
    against a fresh buffered formatter, flushes it, and returns the captured
    string. The shape every test that compares formatted output (REPL
    transcripts, [Relation.format] renderings, plan dumps) starts with. *)

val read_line_from_list :
  output:Format.formatter -> string list -> prompt:string -> string option
(** [read_line_from_list ~output lines] returns a callback suitable for
    [Repl.run]'s [~read_line] argument. Each call writes the prompt to [output],
    so a captured transcript reads like a terminal session, then returns the
    next string in [lines]; once exhausted, every call returns [None] (mirroring
    the contract a real stdin closure has at EOF). *)

(** {1 Fixture rows and testables} *)

val expected_users_rows : Row.value list
(** The five [users] fixture rows, as {!Fixture.users_rows}. *)

val expected_orders_rows : Row.value list
(** The six [orders] fixture rows, as {!Fixture.orders_rows}. Dave (user id 4)
    deliberately has no orders; Alice (id 1) and Carol (id 3) each have two. *)

val row_list_testable : Row.value list Alcotest.testable
(** Alcotest testable for a list of [Row.value]s. Polymorphic-equality based.
    The printer renders one row per line, each as its comma-separated values in
    brackets ([[1, "Alice", true]]), so failure diffs surface the offending row
    rather than [\<rows\> vs \<rows\>]. *)

val physical_testable : Plan.Physical.t Alcotest.testable
(** Alcotest testable for a [Physical.t]. Polymorphic-equality based; the
    printer is [Physical.format], so failure diffs show the EXPLAIN-style
    operator tree for both expected and actual plans. *)

(** {1 Column references and expressions} *)

val column_reference : string -> Surface_ra.Ast.column_reference
(** Build a bare (unqualified) [Surface_ra.Ast.column_reference]. *)

val qualified_column_reference :
  qualifier:string -> name:string -> Surface_ra.Ast.column_reference
(** Build a qualified [Surface_ra.Ast.column_reference]. *)

val row_column_reference : string -> Row.column_reference
(** Build a bare (unqualified) [Row.column_reference]. Used in test sites that
    construct values at the logical / physical layers, where the column
    reference is still {!Row.column_reference}. *)

val qualified_row_column_reference :
  qualifier:string -> name:string -> Row.column_reference
(** Build a qualified [Row.column_reference]. *)

val expression_column : string -> _ Expression.t
(** An [Expression.t] referring to a bare (unqualified) column. *)

val expression_qualified_column :
  qualifier:string -> name:string -> _ Expression.t
(** An [Expression.t] referring to a qualified column. *)

val expression_literal : Scalar.value -> _ Expression.t
(** An [Expression.t] wrapping a literal value. *)

val expression_compare :
  left:'plan Expression.t ->
  operator:Expression.comparison_operator ->
  right:'plan Expression.t ->
  'plan Expression.t
(** An [Expression.t] comparing two sub-expressions. The keyword arguments
    mirror the record fields so the call site reads close to the expression's
    source form. *)

val expression_and :
  left:'plan Expression.t -> right:'plan Expression.t -> 'plan Expression.t
(** An [Expression.t] composing two sub-expressions with logical AND. *)

val expression_or :
  left:'plan Expression.t -> right:'plan Expression.t -> 'plan Expression.t
(** An [Expression.t] composing two sub-expressions with logical OR. *)

val expression_not : 'plan Expression.t -> 'plan Expression.t
(** An [Expression.t] negating a sub-expression. *)

val ast_expression_column : string -> Surface_ra.Ast.expression
(** An [Ast.expression] referring to a bare (unqualified) column. *)

val ast_expression_qualified_column :
  qualifier:string -> name:string -> Surface_ra.Ast.expression
(** An [Ast.expression] referring to a qualified column. *)

val ast_expression_literal : Scalar.value -> Surface_ra.Ast.expression
(** An [Ast.expression] wrapping a literal value. *)

val ast_expression_compare :
  left:Surface_ra.Ast.expression ->
  operator:Surface_ra.Ast.comparison_operator ->
  right:Surface_ra.Ast.expression ->
  Surface_ra.Ast.expression
(** An [Ast.expression] comparing two sub-expressions. The keyword arguments
    mirror the record fields so the call site reads close to the expression's
    source form. *)

val ast_expression_and :
  left:Surface_ra.Ast.expression ->
  right:Surface_ra.Ast.expression ->
  Surface_ra.Ast.expression
(** An [Ast.expression] composing two sub-expressions with logical AND. *)

val ast_expression_or :
  left:Surface_ra.Ast.expression ->
  right:Surface_ra.Ast.expression ->
  Surface_ra.Ast.expression
(** An [Ast.expression] composing two sub-expressions with logical OR. *)

val ast_expression_not : Surface_ra.Ast.expression -> Surface_ra.Ast.expression
(** An [Ast.expression] negating a sub-expression. *)

(** {1 Pipeline integration}

    The [with_query_*] helpers run a query, written in the redesigned RA syntax
    (the REPL's [--ra-next]), the way the REPL does, typecheck included, so an
    ill-typed query fails with its rendered typecheck errors (as a [Failure])
    rather than reaching an evaluator arm that assumes typecheck has run. *)

val expect_relation :
  ([ `Set | `Bag ] Relation.t -> 'a) -> [ `Set | `Bag ] Term.t -> 'a
(** [expect_relation callback term] applies [callback] to the relation inside
    [term], failing the running test with [Alcotest.fail] if [term] is any other
    arm. Wraps an existing relation-shaped callback for use against
    [Eval.eval_read], which hands its continuation a [Term.t]. *)

val noop_catalog : string -> Relation.kind option
(** A catalog callback that knows about no tables. Use in [Translate]-level unit
    tests that don't exercise schema-dependent rewrites; the catalog is
    consulted only for [IndexLookup] recognition, so a [None]-everywhere
    callback yields a catalog-free translation. *)

val make_catalog :
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  string ->
  Relation.kind option
(** [make_catalog environment transaction] returns a catalog callback bound to
    [environment] and [transaction], so that [Translate] sees the real fixture
    schemas. *)

val with_query_result : string -> (Row.value list -> 'a) -> 'a
(** [with_query_result query check_rows] runs [query] through the full parse /
    lower / translate / eval pipeline against the standard fixture and calls
    [check_rows] with the resulting list of rows. The temp directory, LMDB
    environment, fixture population, and read transaction are all set up and
    torn down around the call. *)

val with_query_kind : string -> (Relation.kind -> 'a) -> 'a
(** [with_query_kind query check_kind] runs [query] through the full parse /
    lower / translate / eval pipeline against the standard fixture and calls
    [check_kind] with the resulting [Relation.kind] from the
    [Term.Relation_kind] arm. Fails the running test if [Eval] hands back any
    other arm. Mirrors {!with_query_result} for queries that yield a kind rather
    than rows, which is currently the [type] operator. *)

val with_query_scalar_value : string -> (Scalar.value -> 'a) -> 'a
(** [with_query_scalar_value query check_value] runs [query] through the full
    parse / lower / translate / eval pipeline and calls [check_value] with the
    {!Scalar.value} from the [Term.Scalar_value] arm. Fails the running test if
    [Eval] hands back any other arm. Mirrors {!with_query_result} for queries
    whose pipeline source is a scalar literal. *)

val with_query_scalar_kind : string -> (Scalar.kind -> 'a) -> 'a
(** [with_query_scalar_kind query check_kind] runs [query] through the full
    parse / lower / translate / eval pipeline and calls [check_kind] with the
    {!Scalar.kind} from the [Term.Scalar_kind] arm. Fails the running test if
    [Eval] hands back any other arm. Mirrors {!with_query_kind} for queries
    whose [| type] step sits over a scalar source. *)

val with_query_row_value : string -> (Row.t -> 'a) -> 'a
(** [with_query_row_value query check_row] runs [query] through the full parse /
    lower / translate / eval pipeline and calls [check_row] with the {!Row.t}
    from the [Term.Row_value] arm. Fails the running test if [Eval] hands back
    any other arm. Mirrors {!with_query_result} for queries whose pipeline
    source is a row literal. *)

val with_query_row_kind : string -> (Row.kind -> 'a) -> 'a
(** [with_query_row_kind query check_kind] runs [query] through the full parse /
    lower / translate / eval pipeline and calls [check_kind] with the
    {!Row.kind} from the [Term.Row_kind] arm. Fails the running test if [Eval]
    hands back any other arm. Mirrors {!with_query_kind} for queries whose
    [| type] step sits over a row source. *)

val with_query_failure : label:string -> expected:exn -> string -> unit
(** [with_query_failure ~label ~expected query] runs [query] through the full
    pipeline ([Typecheck] included, mirroring the REPL) and asserts that the run
    raises [expected]. Typecheck failures are repackaged as a [Failure] carrying
    the rendered errors joined by newlines, so callers can match the user-facing
    wording without caring which pass produced it. [label] is the description
    shown in test output. *)

val evaluate_against_fixture : Plan.Physical.t -> Relation.kind * Row.value list
(** [evaluate_against_fixture plan] populates the standard fixture and evaluates
    [plan] inside a read transaction, returning the resulting kind and rows. The
    temp directory, LMDB environment, fixture population, and read transaction
    are all set up and torn down around the call. *)

(** {1 String checks} *)

val contains_substring : string -> string -> bool
(** [contains_substring haystack needle] is [true] if [needle] appears anywhere
    in [haystack]. *)

val count_substring : string -> string -> int
(** [count_substring haystack needle] is the number of (possibly overlapping)
    occurrences of [needle] in [haystack]. Returns [0] when [needle] is empty or
    longer than [haystack]. Useful when an assertion needs to count occurrences
    rather than test for presence, such as checking that a table name appears in
    exactly one listing block of a REPL transcript. *)
