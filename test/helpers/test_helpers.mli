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
    - [Expression.t] constructors ({!expression_attribute_reference},
      {!expression_compare}, …) that read close to the expression's source form
      at the call site.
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
module Execution := Dovetail_execution
module Frontend := Dovetail_frontend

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

val with_empty_read_transaction :
  (Storage.Engine.environment -> [ `Read ] Storage.Engine.transaction -> 'a) ->
  'a
(** [with_empty_read_transaction body] runs [body environment transaction] in a
    read transaction on a new, empty environment, and tears both down on exit.
    For plans that don't read storage but still need a transaction to run in; a
    test notices if such a plan starts touching tables. *)

val find_uuids : ?from:int -> string -> Uuidm.t list
(** [find_uuids text] is every UUID written in [text], in order, repeats
    included. [from] is the position to start at, the beginning by default. *)

val number_uuids : string -> string
(** [number_uuids text] is [text] with each UUID replaced by [<uuid 1>],
    [<uuid 2>] and so on, in the order they first appear. A repeated UUID gets
    the same number, so two texts whose generated UUIDs differ come out the same
    if they use them in the same way. *)

val plain_declaration : Relation.kind -> Table_declaration.t
(** [plain_declaration kind] declares a table of [kind] with no settings of its
    own. *)

val schema_of_kinds : (string * Relation.kind) list -> Schema.t
(** [schema_of_kinds kinds] is a schema of plain tables, from each one's name
    and kind. *)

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
    transcripts, printed results, plan dumps) starts with. *)

val read_line_from_list :
  output:Format.formatter -> string list -> prompt:string -> Frontend.Repl.input
(** [read_line_from_list ~output lines] returns a callback suitable for
    [Repl.run]'s [~read_line] argument. Each call writes the prompt to [output],
    so a captured transcript reads like a terminal session, then returns the
    next string in [lines]; once exhausted, every call returns [End_of_input]
    (mirroring the contract a real stdin closure has at EOF). *)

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

val row_testable : Row.t Alcotest.testable
(** Alcotest testable for a [Row.t]. Polymorphic-equality based; failures print
    the row as the REPL would, as an RA row literal. *)

val row_kind_testable : Row.kind Alcotest.testable
(** Alcotest testable for a [Row.kind], printed as an RA row type. *)

val relation_kind_testable : Relation.kind Alcotest.testable
(** Alcotest testable for a [Relation.kind], printed as an RA relation type. *)

val format_term : Format.formatter -> _ Term.t -> unit
(** [format_term formatter term] writes [term] as the REPL's RA surface would,
    via [Surface_ra.Printer.format]. *)

(** {1 Attribute references and expressions} *)

val row_attribute_reference : string -> Row.attribute_reference
(** Build a bare (unqualified) [Row.attribute_reference]. *)

val qualified_row_attribute_reference :
  qualifier:string -> name:string -> Row.attribute_reference
(** Build a qualified [Row.attribute_reference]. *)

val expression_attribute_reference : string -> _ Expression.t
(** An [Expression.t] referring to a bare (unqualified) attribute. *)

val expression_qualified_attribute_reference :
  qualifier:string -> name:string -> _ Expression.t
(** An [Expression.t] referring to a qualified attribute. *)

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

val physical_subquery : Plan.Physical.t -> Plan.Physical.subquery
(** [physical_subquery plan] is [plan] as a subquery that runs once per row, for
    a test that builds a physical [exists], [in] or [only] by hand. *)

val key_index : string list -> Index.t
(** [key_index attribute_names] is the index that comes with a key of
    [attribute_names]. *)

val index_on : string -> Index.t
(** [index_on attribute_name] is an index made with [index] on [attribute_name].
*)

val lookup_join :
  ?inner_qualifier:string ->
  ?inner_predicate:Plan.Physical.expression ->
  inner_table_name:string ->
  key:(string * Row.attribute_reference) list ->
  inner_position:[ `Left | `Right ] ->
  Plan.Physical.t ->
  Plan.Physical.t
(** [lookup_join ?inner_qualifier ?inner_predicate ~inner_table_name ~key
     ~inner_position outer] is the [Plan.Physical.Lookup_join] with those
    attributes. [key] gives a value for the inner's whole key. Tests build the
    node through this function, so that adding a field to it doesn't mean
    editing all of them. *)

val projection_entries :
  Row.attribute_reference list -> Plan.Projection.entry list
(** [projection_entries references] is a logical projection's entries keeping
    each of [references] under its own name, as a project of plain names lowers
    to. *)

(** {1 Pipeline integration}

    The [with_query_*] helpers run a query, written in the RA syntax, the way
    the REPL does, typecheck included, so an ill-typed query fails with its
    rendered typecheck errors (as a [Failure]) rather than reaching an evaluator
    arm that assumes typecheck has run. *)

val expect_relation :
  ([ `Set | `Bag ] Relation.t -> 'a) -> [ `Set | `Bag ] Term.t -> 'a
(** [expect_relation callback term] applies [callback] to the relation inside
    [term], failing the running test with [Alcotest.fail] if [term] is any other
    arm. Wraps an existing relation-shaped callback for use against
    [Eval.eval_read], which hands its continuation a [Term.t]. *)

val find_no_table : string -> Plan.Table_summary.t option
(** A table lookup that knows about no tables. Use in [Translate]-level unit
    tests whose plans don't depend on a table's kind: with it the rewrites that
    use a key never fire, and [Translate.translate] raises [Invalid_argument] on
    a subquery with outer references or a join whose condition equates two
    attributes. *)

val pick_first_candidate :
  limit:int ->
  (Index.t * Attribute_range.t) list ->
  (Index.t * Attribute_range.t) option
(** [pick_first_candidate ~limit candidates] is the first of [candidates]. Use
    as the [find_index_with_fewest_reads] of a made-up table summary, in tests
    that aren't about how many rows an index finds. *)

val find_table_with_kind :
  (string -> Relation.kind option) -> string -> Plan.Table_summary.t option
(** [find_table_with_kind find_table_kind] is a table lookup that gives plain
    tables of the kinds [find_table_kind] knows, all with the same number of
    rows. Use in [Translate]-level unit tests that aren't about how many rows a
    table has. *)

val find_stored_table :
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  string ->
  Plan.Table_summary.t option
(** [find_stored_table environment transaction] is a table lookup for the tables
    in [environment] now, so that [Translate] sees the real fixture tables. *)

val with_query_result : string -> (Row.value list -> 'a) -> 'a
(** [with_query_result query check_rows] runs [query] through the full parse /
    lower / translate / eval pipeline against the standard fixture and calls
    [check_rows] with the resulting list of rows. The temp directory, LMDB
    environment, fixture population, and read transaction are all set up and
    torn down around the call. *)

val count_query_work :
  ?extra_user_count:int -> string -> Execution.Work_counts.t
(** [count_query_work query] runs [query] as {!with_query_result} does, reads
    all its rows, and returns the work that took. The fixture has
    [extra_user_count] more users than usual, with no orders; the default is
    none. *)

val count_sql_query_work :
  ?extra_user_count:int -> string -> Execution.Work_counts.t
(** [count_sql_query_work query] is {!count_query_work} for a SQL [query] rather
    than an RA one. *)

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
