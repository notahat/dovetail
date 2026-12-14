(** Tests for [Typecheck].

    The pass walks a [Logical.t] against a snapshotted schema and accumulates
    structured errors. Tests assert both the structured variant and its rendered
    form for each error class. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let empty_schema : Schema.t = schema_of_kinds []

let logical_testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<logical>")) ( = )

let error_list_testable =
  Alcotest.testable
    (Fmt.of_to_string (fun errors ->
         String.concat " | " (List.map Typecheck.render errors)))
    ( = )

(* Three attributes, all qualified to "orders". Used as a stand-in target
   kind for the Insert tests below. *)
let orders_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "orders" };
        { name = "description"; kind = String; qualifier = Some "orders" };
        { name = "amount"; kind = Int64; qualifier = Some "orders" };
      ];
    refinements = [ Key [ { qualifier = Some "orders"; name = "id" } ] ];
  }

(* Build an [Insert] of a [Relation_literal] whose [kind] is derived from the
   supplied [pairs] (one per attribute). Values are placeholders: these tests
   only check that attribute names agree. *)
let insert_literal ~table_name ~pairs : Logical.t =
  let row_kind =
    List.map
      (fun (name, value) : Row.attribute ->
        { name; kind = Scalar.kind_of value; qualifier = None })
      pairs
  in
  let row = List.map snd pairs in
  Insert
    {
      table_name;
      source =
        Relation_literal
          { kind = { row_kind; refinements = [] }; rows = [ row ] };
    }

let orders_schema : Schema.t = schema_of_kinds [ ("orders", orders_kind) ]

let test_no_op_pass_returns_input_unchanged () =
  (* The schema has to know about the scanned table for the pass to be a
     no-op now that Typecheck checks unknown sources. *)
  let users_kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Int64; qualifier = Some "users" } ];
      refinements = [];
    }
  in
  let schema : Schema.t = schema_of_kinds [ ("users", users_kind) ] in
  let plan : Logical.t = Scan { table_name = "users"; written_as = "scan" } in
  match Typecheck.typecheck ~schema plan with
  | Ok result -> Alcotest.(check logical_testable) "plan unchanged" plan result
  | Error _ -> Alcotest.fail "expected Ok with no errors"

let test_insert_with_missing_attributes_reports_structured_error () =
  let plan =
    insert_literal ~table_name:"orders" ~pairs:[ ("id", Scalar.Int64 9L) ]
    (* description and amount missing. *)
  in
  let expected : Typecheck.error list =
    [
      Insert_attribute_mismatch
        {
          table_name = "orders";
          missing = [ "description"; "amount" ];
          extra = [];
        };
    ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected an Insert_attribute_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable) "structured mismatch" expected errors

let test_insert_with_missing_attributes_renders_with_insert_prefix () =
  let error : Typecheck.error =
    Insert_attribute_mismatch
      {
        table_name = "orders";
        missing = [ "description"; "amount" ];
        extra = [];
      }
  in
  Alcotest.(check string)
    "rendered missing-attributes error"
    "insert: into \"orders\": missing attribute(s): \"description\", \"amount\""
    (Typecheck.render error)

let test_insert_with_unknown_attributes_renders_with_insert_prefix () =
  let error : Typecheck.error =
    Insert_attribute_mismatch
      { table_name = "orders"; missing = []; extra = [ "colour" ] }
  in
  Alcotest.(check string)
    "rendered unknown-attributes error"
    "insert: into \"orders\": unknown attribute(s): \"colour\""
    (Typecheck.render error)

let test_insert_with_both_missing_and_unknown_renders_both_halves () =
  let error : Typecheck.error =
    Insert_attribute_mismatch
      { table_name = "orders"; missing = [ "amount" ]; extra = [ "colour" ] }
  in
  Alcotest.(check string)
    "rendered combined error"
    "insert: into \"orders\": missing attribute(s): \"amount\"; unknown \
     attribute(s): \"colour\""
    (Typecheck.render error)

(* [orders_kind]'s attributes, qualified to "orders_archive" instead. *)
let orders_archive_kind : Relation.kind =
  Result.get_ok (Relation.requalify_kind ~qualifier:"archive" orders_kind)

(* A table whose only attribute shares a bare name with [orders]' [id]. *)
let users_kind : Relation.kind =
  {
    row_kind = [ { name = "id"; kind = Int64; qualifier = Some "users" } ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let insert_schema : Schema.t =
  schema_of_kinds
    [
      ("orders", orders_kind);
      ("archive", orders_archive_kind);
      ("users", users_kind);
    ]

let test_insert_from_a_scan_checks_the_attributes () =
  let plan : Logical.t =
    Insert
      {
        table_name = "orders";
        source = Scan { table_name = "users"; written_as = "scan" };
      }
  in
  let expected : Typecheck.error list =
    [
      Insert_attribute_mismatch
        {
          table_name = "orders";
          missing = [ "description"; "amount" ];
          extra = [];
        };
    ]
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected an Insert_attribute_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable) "structured mismatch" expected errors

let test_insert_matches_attributes_by_bare_name () =
  let plan : Logical.t =
    Insert
      {
        table_name = "orders";
        source = Scan { table_name = "archive"; written_as = "scan" };
      }
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.fail (String.concat " | " (List.map Typecheck.render errors))

let test_insert_with_a_repeated_bare_name_reports_structured_error () =
  let plan : Logical.t =
    Insert
      {
        table_name = "orders";
        source =
          Cross_product
            {
              left = Scan { table_name = "archive"; written_as = "scan" };
              right = Scan { table_name = "users"; written_as = "scan" };
              written_as = "cross";
            };
      }
  in
  let expected : Typecheck.error list =
    [
      Insert_repeated_attribute { table_name = "orders"; attribute_name = "id" };
    ]
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected an Insert_repeated_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured repeated attribute" expected errors

let test_insert_repeated_attribute_renders_with_insert_prefix () =
  let error : Typecheck.error =
    Insert_repeated_attribute { table_name = "orders"; attribute_name = "id" }
  in
  Alcotest.(check string)
    "rendered repeated-attribute error"
    "insert: into \"orders\": two attributes named \"id\"; project or rename \
     one"
    (Typecheck.render error)

let test_insert_skips_attribute_checks_when_the_source_has_errors () =
  let plan : Logical.t =
    Insert
      {
        table_name = "orders";
        source = Scan { table_name = "ghost"; written_as = "scan" };
      }
  in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "ghost" } ]
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the source's error" expected errors

let test_insert_into_unknown_table_reports_structured_error () =
  let plan =
    insert_literal ~table_name:"widgets" ~pairs:[ ("id", Scalar.Int64 1L) ]
  in
  let expected : Typecheck.error list =
    [ Insert_unknown_table { table_name = "widgets" } ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured unknown insert target" expected errors

let test_unknown_table_renders_with_insert_prefix () =
  let error : Typecheck.error =
    Insert_unknown_table { table_name = "widgets" }
  in
  Alcotest.(check string)
    "rendered insert-target unknown-table error"
    "insert: into \"widgets\": unknown table" (Typecheck.render error)

let test_scan_of_unknown_table_reports_structured_error () =
  let plan : Logical.t = Scan { table_name = "ghost"; written_as = "scan" } in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "ghost" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured unknown scan target" expected errors

let test_unknown_table_renders_with_scan_prefix () =
  let error : Typecheck.error =
    Scan_unknown_table { written_as = "scan"; table_name = "ghost" }
  in
  Alcotest.(check string)
    "rendered scan unknown-table error" "scan: unknown table \"ghost\""
    (Typecheck.render error)

let test_drop_of_unknown_table_reports_structured_error () =
  let plan : Logical.t = Drop_table { table_name = "ghost" } in
  let expected : Typecheck.error list =
    [ Drop_table_unknown_table { table_name = "ghost" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Drop_table_unknown_table error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured unknown drop target" expected errors

let test_drop_unknown_table_renders_with_drop_prefix () =
  Alcotest.(check string)
    "rendered drop unknown-table error" "drop: \"ghost\": unknown table"
    (Typecheck.render (Drop_table_unknown_table { table_name = "ghost" }))

let test_create_of_existing_table_reports_structured_error () =
  let new_table_kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
      refinements = [ Key [ row_attribute_reference "id" ] ];
    }
  in
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "orders";
        source = Relation_type_literal new_table_kind;
      }
  in
  let expected : Typecheck.error list =
    [ Create_table_already_exists { table_name = "orders" } ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_already_exists error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured existing create target" expected errors

let test_create_existing_table_renders_with_create_prefix () =
  Alcotest.(check string)
    "rendered create existing-table error"
    "create: \"orders\": table already exists"
    (Typecheck.render (Create_table_already_exists { table_name = "orders" }))

let test_insert_with_kind_mismatch_reports_structured_error () =
  let plan =
    insert_literal ~table_name:"orders"
      ~pairs:
        [
          ("id", Scalar.Int64 9L);
          ("description", Scalar.String "Pretzel");
          (* amount expects Int64; supply a String. *)
          ("amount", Scalar.String "nine");
        ]
  in
  let expected : Typecheck.error list =
    [
      Insert_kind_mismatch
        {
          table_name = "orders";
          attribute_name = "amount";
          expected = Int64;
          actual = String;
        };
    ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected an Insert_kind_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured kind mismatch" expected errors

let test_insert_kind_mismatch_renders_with_insert_prefix () =
  let error : Typecheck.error =
    Insert_kind_mismatch
      {
        table_name = "orders";
        attribute_name = "amount";
        expected = Int64;
        actual = String;
      }
  in
  Alcotest.(check string)
    "rendered kind-mismatch error"
    "insert: into \"orders\": attribute \"amount\" expects int64, got string"
    (Typecheck.render error)

(* A two-attribute literal used as the input of [Restrict] / [Project] tests
   below. Kind is declared inline so the typecheck walker can derive the
   input row kind without a schema lookup. *)
let two_attribute_literal : Logical.t =
  Relation_literal
    {
      kind =
        {
          row_kind =
            [
              { name = "id"; kind = Int64; qualifier = None };
              { name = "description"; kind = String; qualifier = None };
            ];
          refinements = [];
        };
      rows = [];
    }

let two_attribute_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = None };
    { name = "description"; kind = String; qualifier = None };
  ]

let test_restrict_with_unresolved_attribute_reports_structured_error () =
  let predicate : Logical.t Expression.t =
    Compare
      {
        left = Attribute_reference { qualifier = None; name = "missing" };
        operator = Equal;
        right = Literal (Scalar.Int64 1L);
      }
  in
  let plan : Logical.t =
    Restrict
      { input = two_attribute_literal; predicate; written_as = "restrict" }
  in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "missing" };
          scope = [ two_attribute_row_kind ];
          written_as = "restrict";
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured unresolved" expected errors

let test_restrict_unknown_attribute_renders_with_restrict_prefix () =
  let error : Typecheck.error =
    Unresolved_attribute
      {
        attribute_reference = { qualifier = None; name = "missing" };
        scope = [ two_attribute_row_kind ];
        written_as = "restrict";
      }
  in
  Alcotest.(check string)
    "rendered unknown attribute" "restrict: unknown attribute \"missing\""
    (Typecheck.render error)

let test_restrict_qualified_unknown_renders_dotted () =
  let error : Typecheck.error =
    Unresolved_attribute
      {
        attribute_reference = { qualifier = Some "users"; name = "id" };
        scope = [ two_attribute_row_kind ];
        written_as = "restrict";
      }
  in
  Alcotest.(check string)
    "rendered qualified unknown" "restrict: unknown attribute \"users.id\""
    (Typecheck.render error)

let test_restrict_with_ambiguous_bare_reference_reports_structured_error () =
  (* Cross-product produces a row kind with [id] in both qualifiers; a bare
     [Attribute_reference { name = "id" }] then refers to both. *)
  let left : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [ { name = "id"; kind = Int64; qualifier = Some "left" } ];
            refinements = [];
          };
        rows = [];
      }
  in
  let right : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [ { name = "id"; kind = Int64; qualifier = Some "right" } ];
            refinements = [];
          };
        rows = [];
      }
  in
  let predicate : Logical.t Expression.t =
    Compare
      {
        left = Attribute_reference { qualifier = None; name = "id" };
        operator = Equal;
        right = Literal (Scalar.Int64 1L);
      }
  in
  let plan : Logical.t =
    Restrict
      {
        input = Cross_product { left; right; written_as = "cross" };
        predicate;
        written_as = "restrict";
      }
  in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "id" };
          scope =
            [
              [
                { name = "id"; kind = Int64; qualifier = Some "left" };
                { name = "id"; kind = Int64; qualifier = Some "right" };
              ];
            ];
          written_as = "restrict";
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured ambiguous" expected errors

let test_restrict_with_compare_kind_mismatch_reports_structured_error () =
  let predicate : Logical.t Expression.t =
    Compare
      {
        left = Attribute_reference { qualifier = None; name = "description" };
        operator = Equal;
        right = Literal (Scalar.Int64 1L);
      }
  in
  let plan : Logical.t =
    Restrict
      { input = two_attribute_literal; predicate; written_as = "restrict" }
  in
  let expected : Typecheck.error list =
    [
      Compare_kind_mismatch
        {
          written_as = "restrict";
          left = Attribute_reference { qualifier = None; name = "description" };
          left_kind = String;
          right = Literal (Scalar.Int64 1L);
          right_kind = Int64;
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Compare_kind_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured kind mismatch" expected errors

let test_compare_kind_mismatch_renders_with_operator_prefix () =
  let error : Typecheck.error =
    Compare_kind_mismatch
      {
        written_as = "restrict";
        left = Attribute_reference { qualifier = None; name = "description" };
        left_kind = String;
        right = Literal (Scalar.Int64 1L);
        right_kind = Int64;
      }
  in
  Alcotest.(check string)
    "rendered compare mismatch"
    "restrict: can't compare `description` (string) with `1` (int64)"
    (Typecheck.render error)

let test_restrict_with_ordering_on_bool_reports_structured_error () =
  (* Two-attribute literal with a Bool attribute so the ordering check fires
     without a kind-mismatch error masking it. *)
  let input : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [
                { name = "active"; kind = Bool; qualifier = None };
                { name = "also_active"; kind = Bool; qualifier = None };
              ];
            refinements = [];
          };
        rows = [];
      }
  in
  let predicate : Logical.t Expression.t =
    Compare
      {
        left = Attribute_reference { qualifier = None; name = "active" };
        operator = Greater;
        right = Attribute_reference { qualifier = None; name = "also_active" };
      }
  in
  let plan : Logical.t =
    Restrict { input; predicate; written_as = "restrict" }
  in
  let expected : Typecheck.error list =
    [
      Ordering_operator_on_unordered_kind
        { written_as = "restrict"; comparison_operator = Greater; kind = Bool };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ ->
      Alcotest.fail "expected an Ordering_operator_on_unordered_kind error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured ordering error" expected errors

let test_ordering_on_bool_renders_with_operator_prefix () =
  let error : Typecheck.error =
    Ordering_operator_on_unordered_kind
      { written_as = "restrict"; comparison_operator = Greater; kind = Bool }
  in
  Alcotest.(check string)
    "rendered ordering error"
    "restrict: ordering operator `>` is not defined for bool"
    (Typecheck.render error)

let test_restrict_skips_ordering_check_when_kinds_disagree () =
  (* When the two sides of a Compare have different kinds, the
     mismatch error is enough; we don't also emit an ordering error. *)
  let predicate : Logical.t Expression.t =
    Compare
      {
        left = Attribute_reference { qualifier = None; name = "description" };
        operator = Greater;
        right = Literal (Scalar.Int64 1L);
      }
  in
  let plan : Logical.t =
    Restrict
      { input = two_attribute_literal; predicate; written_as = "restrict" }
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected one Compare_kind_mismatch error"
  | Error errors ->
      let count = List.length errors in
      Alcotest.(check int) "exactly one error" 1 count

(* A relation literal with an optional [phone] attribute, for comparisons that
   mix [string?] and [string]. *)
let phones_literal : Logical.t =
  Relation_literal
    {
      kind =
        {
          row_kind =
            [
              { name = "id"; kind = Int64; qualifier = None };
              { name = "phone"; kind = Optional String; qualifier = None };
            ];
          refinements = [];
        };
      rows = [];
    }

let restrict_phones ~left ~operator ~right : Logical.t =
  Restrict
    {
      input = phones_literal;
      predicate = Compare { left; operator; right };
      written_as = "restrict";
    }

let phone : Logical.t Expression.t =
  Attribute_reference { qualifier = None; name = "phone" }

let test_restrict_compares_an_optional_attribute_with_a_value_either_way () =
  let value : Logical.t Expression.t = Literal (Scalar.String "555-1234") in
  List.iter
    (fun (description, plan) ->
      match Typecheck.typecheck ~schema:empty_schema plan with
      | Ok _ -> ()
      | Error errors ->
          Alcotest.failf "%s: unexpected errors: %s" description
            (String.concat "; " (List.map Typecheck.render errors)))
    [
      ( "optional on the left",
        restrict_phones ~left:phone ~operator:Equal ~right:value );
      ( "optional on the right",
        restrict_phones ~left:value ~operator:Not_equal ~right:phone );
    ]

let test_restrict_ordering_an_optional_attribute_reports_its_type () =
  let value : Logical.t Expression.t = Literal (Scalar.String "555") in
  let expected : Typecheck.error list =
    [
      Ordering_operator_on_unordered_kind
        {
          written_as = "restrict";
          comparison_operator = Less;
          kind = Optional String;
        };
    ]
  in
  List.iter
    (fun (description, plan) ->
      match Typecheck.typecheck ~schema:empty_schema plan with
      | Ok _ -> Alcotest.failf "%s: expected an ordering error" description
      | Error errors ->
          Alcotest.(check error_list_testable) description expected errors)
    [
      ( "optional on the left",
        restrict_phones ~left:phone ~operator:Less ~right:value );
      ( "optional on the right",
        restrict_phones ~left:value ~operator:Less ~right:phone );
    ]

let test_ordering_on_an_optional_type_renders_the_type () =
  let error : Typecheck.error =
    Ordering_operator_on_unordered_kind
      {
        written_as = "restrict";
        comparison_operator = Less;
        kind = Optional String;
      }
  in
  Alcotest.(check string)
    "rendered ordering error"
    "restrict: ordering operator `<` is not defined for string?; give a \
     default with `??` first"
    (Typecheck.render error)

let expect_no_errors ~schema plan =
  match Typecheck.typecheck ~schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got %s"
        (String.concat "; " (List.map Typecheck.render errors))

let test_insert_puts_a_present_value_into_an_optional_attribute () =
  let phones_kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "phone"; kind = Optional String; qualifier = None };
        ];
      refinements = [ Key [ row_attribute_reference "id" ] ];
    }
  in
  let source : Logical.t =
    Row_literal
      {
        attribute_values =
          [
            (row_attribute_reference "id", Scalar.Int64 1L);
            (row_attribute_reference "phone", Scalar.String "555");
          ];
      }
  in
  expect_no_errors
    ~schema:(schema_of_kinds [ ("phones", phones_kind) ])
    (Insert { table_name = "phones"; source })

let test_relation_literal_takes_a_present_value_under_an_optional_type () =
  let literal : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [ { name = "phone"; kind = Optional String; qualifier = None } ];
            refinements = [];
          };
        rows = [ [ Scalar.String "555" ] ];
      }
  in
  expect_no_errors ~schema:empty_schema literal

let none : Logical.t Expression.t = Literal Scalar.None

let id_attribute : Logical.t Expression.t =
  Attribute_reference { qualifier = None; name = "id" }

let typecheck_errors ?(schema = empty_schema) plan =
  match Typecheck.typecheck ~schema plan with
  | Ok _ -> []
  | Error errors -> errors

let scan table_name : Logical.t = Scan { table_name; written_as = "scan" }

(* [plan] under a new qualifier, so it can be crossed with another relation
   that has the same attributes. *)
let renamed plan : Logical.t = Requalify { input = plan; qualifier = "renamed" }

let cross left right : Logical.t =
  Cross_product { left; right; written_as = "cross" }

let restrict_where_exists ~subquery input : Logical.t =
  Restrict { input; predicate = Exists subquery; written_as = "restrict" }

let insert_into_orders source : Logical.t =
  Insert { table_name = "orders"; source }

let an_order =
  insert_literal ~table_name:"orders"
    ~pairs:
      [
        ("id", Scalar.Int64 1L);
        ("description", Scalar.String "Tea");
        ("amount", Scalar.Int64 1L);
      ]

let test_a_query_can't_read_a_table_it_inserts_into () =
  List.iter
    (fun (description, plan) ->
      Alcotest.(check error_list_testable)
        description
        [ Insert_table_read_elsewhere { table_name = "orders" } ]
        (typecheck_errors ~schema:insert_schema plan))
    [
      ("read on the left", cross (renamed (scan "orders")) an_order);
      ("read on the right", cross an_order (renamed (scan "orders")));
      ( "read in an earlier stage",
        cross (cross (scan "users") (renamed (scan "orders"))) an_order );
      ( "read in a subquery of a later stage",
        restrict_where_exists ~subquery:(scan "orders") an_order );
      ( "read in a subquery inside a subquery",
        restrict_where_exists
          ~subquery:
            (restrict_where_exists ~subquery:(scan "orders") (scan "users"))
          an_order );
      ( "read beside an insert inside another insert's source",
        insert_into_orders
          (restrict_where_exists ~subquery:(scan "orders") an_order) );
      ( "read twice",
        restrict_where_exists ~subquery:(scan "orders")
          (cross an_order (renamed (scan "orders"))) );
    ]

let test_a_query_can_read_other_tables_and_an_insert's_source () =
  List.iter
    (fun (description, plan) ->
      Alcotest.(check error_list_testable)
        description []
        (typecheck_errors ~schema:insert_schema plan))
    [
      ("the insert's own source", insert_into_orders (scan "orders"));
      ( "a subquery in the insert's own source",
        insert_into_orders
          (restrict_where_exists ~subquery:(scan "orders") (scan "orders")) );
      ("a table it doesn't insert into", cross an_order (scan "users"));
      ("the rows of another insert", insert_into_orders an_order);
    ]

let test_insert_table_read_elsewhere_renders_with_insert_prefix () =
  Alcotest.(check string)
    "rendered error"
    "insert: into \"orders\": the rest of the query can't read \"orders\""
    (Typecheck.render (Insert_table_read_elsewhere { table_name = "orders" }))

let test_a_query_can't_use_a_table_it_drops () =
  let drop_orders : Logical.t = Drop_table { table_name = "orders" } in
  List.iter
    (fun (description, plan) ->
      Alcotest.(check error_list_testable)
        description
        [ Drop_table_used_elsewhere { table_name = "orders" } ]
        (typecheck_errors ~schema:insert_schema plan))
    [
      ("read on the left", cross (scan "orders") drop_orders);
      ("read on the right", cross drop_orders (scan "orders"));
      ( "read in a subquery",
        restrict_where_exists ~subquery:(scan "orders") drop_orders );
      ("inserted into", cross an_order drop_orders);
      ("dropped twice", cross drop_orders (renamed drop_orders));
    ]

let test_a_query_can_use_other_tables_beside_a_drop () =
  Alcotest.(check error_list_testable)
    "another table" []
    (typecheck_errors ~schema:insert_schema
       (cross (scan "users") (Drop_table { table_name = "orders" })))

let test_drop_table_used_elsewhere_renders_with_drop_prefix () =
  Alcotest.(check string)
    "rendered error"
    "drop: \"orders\": the rest of the query can't use \"orders\""
    (Typecheck.render (Drop_table_used_elsewhere { table_name = "orders" }))

let test_a_query_can't_create_a_table_twice () =
  let create_widgets : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal orders_kind;
      }
  in
  Alcotest.(check error_list_testable)
    "created on both sides"
    [ Create_table_used_elsewhere { table_name = "widgets" } ]
    (typecheck_errors ~schema:insert_schema
       (cross create_widgets (renamed create_widgets)))

let test_a_query_can_create_two_tables () =
  let create table_name : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name;
        source = Relation_type_literal orders_kind;
      }
  in
  Alcotest.(check error_list_testable)
    "two different tables" []
    (typecheck_errors ~schema:insert_schema
       (cross (create "widgets") (renamed (create "gadgets"))))

let test_create_table_used_elsewhere_renders_with_create_prefix () =
  Alcotest.(check string)
    "rendered error"
    "create: \"widgets\": the rest of the query can't use \"widgets\""
    (Typecheck.render (Create_table_used_elsewhere { table_name = "widgets" }))

let test_restrict_compares_an_optional_attribute_with_none () =
  List.iter
    (fun (description, plan) ->
      Alcotest.(check error_list_testable)
        description [] (typecheck_errors plan))
    [
      ("= none", restrict_phones ~left:phone ~operator:Equal ~right:none);
      ("none =", restrict_phones ~left:none ~operator:Equal ~right:phone);
      ("<> none", restrict_phones ~left:phone ~operator:Not_equal ~right:none);
    ]

let test_restrict_comparing_a_present_attribute_with_none_reports_it () =
  Alcotest.(check error_list_testable)
    "id = none"
    [
      Compare_present_with_none
        { written_as = "restrict"; expression = id_attribute; kind = Int64 };
    ]
    (typecheck_errors
       (restrict_phones ~left:id_attribute ~operator:Equal ~right:none))

let test_compare_present_with_none_renders_the_type () =
  let error : Typecheck.error =
    Compare_present_with_none
      { written_as = "restrict"; expression = id_attribute; kind = Int64 }
  in
  Alcotest.(check string)
    "rendered"
    "restrict: `id` is int64, which is never `none`, so comparing it with \
     `none` is always false"
    (Typecheck.render error)

let test_restrict_comparing_none_with_none_reports_it () =
  Alcotest.(check error_list_testable)
    "none = none"
    [ None_needs_a_type { written_as = "restrict" } ]
    (typecheck_errors (restrict_phones ~left:none ~operator:Equal ~right:none))

let test_none_needs_a_type_renders_a_hint () =
  Alcotest.(check string)
    "rendered"
    "restrict: `none` has no type here; compare it with an optional attribute, \
     or insert it into one"
    (Typecheck.render (None_needs_a_type { written_as = "restrict" }))

let test_restrict_ordering_an_optional_attribute_with_none_reports_it () =
  Alcotest.(check error_list_testable)
    "phone < none"
    [
      Ordering_operator_on_unordered_kind
        {
          written_as = "restrict";
          comparison_operator = Less;
          kind = Optional String;
        };
    ]
    (typecheck_errors (restrict_phones ~left:phone ~operator:Less ~right:none))

let test_restrict_on_none_alone_reports_it () =
  Alcotest.(check error_list_testable)
    "restrict none"
    [ None_needs_a_type { written_as = "restrict" } ]
    (typecheck_errors
       (Restrict
          { input = phones_literal; predicate = none; written_as = "restrict" }))

let test_not_none_reports_it () =
  Alcotest.(check error_list_testable)
    "not none"
    [ None_needs_a_type { written_as = "restrict" } ]
    (typecheck_errors
       (Restrict
          {
            input = phones_literal;
            predicate = Not none;
            written_as = "restrict";
          }))

let test_a_query_of_none_alone_reports_it () =
  Alcotest.(check error_list_testable)
    "none"
    [ None_needs_a_type { written_as = "expression" } ]
    (typecheck_errors (Expression none))

let test_restrict_on_an_optional_bool_reports_it () =
  let input : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [ { name = "active"; kind = Optional Bool; qualifier = None } ];
            refinements = [];
          };
        rows = [];
      }
  in
  let active : Logical.t Expression.t =
    Attribute_reference { qualifier = None; name = "active" }
  in
  Alcotest.(check error_list_testable)
    "restrict active"
    [
      Predicate_not_boolean
        {
          written_as = "restrict";
          expression = active;
          actual_kind = Optional Bool;
        };
    ]
    (typecheck_errors
       (Restrict { input; predicate = active; written_as = "restrict" }))

let test_predicate_on_an_optional_bool_renders_a_hint () =
  Alcotest.(check string)
    "rendered"
    "restrict: expected a bool, got `active` (bool?); give a default with `??` \
     first"
    (Typecheck.render
       (Predicate_not_boolean
          {
            written_as = "restrict";
            expression =
              Attribute_reference { qualifier = None; name = "active" };
            actual_kind = Optional Bool;
          }))

let default value default : Logical.t Expression.t = Default { value; default }
let empty_string : Logical.t Expression.t = Literal (Scalar.String "")
let zero : Logical.t Expression.t = Literal (Scalar.Int64 0L)

let test_restrict_compares_a_defaulted_optional_attribute () =
  List.iter
    (fun (description, plan) ->
      Alcotest.(check error_list_testable)
        description [] (typecheck_errors plan))
    [
      ( "phone ?? \"\" = \"555\"",
        restrict_phones
          ~left:(default phone empty_string)
          ~operator:Equal ~right:(Literal (Scalar.String "555")) );
      ( "phone ?? \"\" < \"6\"",
        restrict_phones
          ~left:(default phone empty_string)
          ~operator:Less ~right:(Literal (Scalar.String "6")) );
      ( "phone ?? phone ?? \"\" < \"6\"",
        restrict_phones
          ~left:(default phone (default phone empty_string))
          ~operator:Less ~right:(Literal (Scalar.String "6")) );
      ( "phone ?? none = none",
        restrict_phones ~left:(default phone none) ~operator:Equal ~right:none
      );
    ]

let test_a_default_of_none_keeps_the_optional_type () =
  Alcotest.(check error_list_testable)
    "phone ?? none < \"6\""
    [
      Ordering_operator_on_unordered_kind
        {
          written_as = "restrict";
          comparison_operator = Less;
          kind = Optional String;
        };
    ]
    (typecheck_errors
       (restrict_phones ~left:(default phone none) ~operator:Less
          ~right:(Literal (Scalar.String "6"))))

let test_a_default_for_a_present_value_reports_it () =
  Alcotest.(check error_list_testable)
    "id ?? 0 = 1"
    [
      Default_for_present_value
        { written_as = "restrict"; value = id_attribute; kind = Int64 };
    ]
    (typecheck_errors
       (restrict_phones
          ~left:(default id_attribute zero)
          ~operator:Equal ~right:(Literal (Scalar.Int64 1L))))

let test_a_default_for_present_value_renders_the_type () =
  Alcotest.(check string)
    "rendered"
    "restrict: `id` is int64, which is never `none`, so its default is never \
     used"
    (Typecheck.render
       (Default_for_present_value
          { written_as = "restrict"; value = id_attribute; kind = Int64 }))

let test_a_default_for_none_reports_it () =
  Alcotest.(check error_list_testable)
    "none ?? \"\" = \"\""
    [ Default_for_none { written_as = "restrict" } ]
    (typecheck_errors
       (restrict_phones
          ~left:(default none empty_string)
          ~operator:Equal ~right:empty_string))

let test_a_default_for_none_renders_a_hint () =
  Alcotest.(check string)
    "rendered"
    "restrict: the left side of `??` is `none`, so the default is always used; \
     write the default on its own"
    (Typecheck.render (Default_for_none { written_as = "restrict" }))

let test_a_default_of_the_wrong_type_reports_it () =
  Alcotest.(check error_list_testable)
    "phone ?? 0 = 0"
    [
      Default_kind_mismatch
        {
          written_as = "restrict";
          value = phone;
          value_kind = Optional String;
          default = zero;
          default_kind = Int64;
        };
    ]
    (typecheck_errors
       (restrict_phones ~left:(default phone zero) ~operator:Equal ~right:zero))

let test_a_default_kind_mismatch_renders_both_types () =
  Alcotest.(check string)
    "rendered"
    "restrict: can't use `0` (int64) as a default for `phone` (string?)"
    (Typecheck.render
       (Default_kind_mismatch
          {
            written_as = "restrict";
            value = phone;
            value_kind = Optional String;
            default = zero;
            default_kind = Int64;
          }))

let test_a_default_reports_an_unknown_attribute_inside_it () =
  let mobile : Logical.t Expression.t =
    Attribute_reference { qualifier = None; name = "mobile" }
  in
  match
    typecheck_errors
      (restrict_phones ~left:(default phone mobile) ~operator:Equal
         ~right:empty_string)
  with
  | [ Unresolved_attribute { attribute_reference; _ } ] ->
      Alcotest.(check string)
        "attribute" "mobile"
        (Row.attribute_reference_to_string attribute_reference)
  | errors ->
      Alcotest.failf "expected one unresolved attribute, got %s"
        (String.concat "; " (List.map Typecheck.render errors))

let phone_row_literal : Logical.t =
  Row_literal
    { attribute_values = [ (row_attribute_reference "phone", Scalar.None) ] }

let test_the_type_of_a_row_literal_with_none_reports_it () =
  Alcotest.(check error_list_testable)
    "{phone: none} | type"
    [ Row_literal_none_needs_a_type { attribute_name = "phone" } ]
    (typecheck_errors (Type_of { input = phone_row_literal }))

let test_row_literal_none_needs_a_type_renders_a_hint () =
  Alcotest.(check string)
    "rendered"
    "row literal: \"phone\" is `none`, which has no type here; a row literal \
     gives `none` a type only when it's inserted into a table"
    (Typecheck.render
       (Row_literal_none_needs_a_type { attribute_name = "phone" }))

let people_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
        { name = "phone"; kind = Optional String; qualifier = None };
      ];
    refinements = [ Key [ row_attribute_reference "id" ] ];
  }

let people_schema : Schema.t = schema_of_kinds [ ("people", people_kind) ]

let insert_person attribute_values : Logical.t =
  Insert
    {
      table_name = "people";
      source =
        Row_literal
          {
            attribute_values =
              List.map
                (fun (name, value) -> (row_attribute_reference name, value))
                attribute_values;
          };
    }

let test_insert_puts_none_into_an_optional_attribute () =
  Alcotest.(check error_list_testable)
    "phone: none" []
    (typecheck_errors ~schema:people_schema
       (insert_person
          [
            ("id", Scalar.Int64 2L);
            ("name", Scalar.String "Bob");
            ("phone", Scalar.None);
          ]))

let test_insert_of_none_into_a_present_attribute_reports_it () =
  Alcotest.(check error_list_testable)
    "name: none"
    [
      Insert_unexpected_none
        { table_name = "people"; attribute_name = "name"; expected = String };
    ]
    (typecheck_errors ~schema:people_schema
       (insert_person
          [
            ("id", Scalar.Int64 2L);
            ("name", Scalar.None);
            ("phone", Scalar.None);
          ]))

let test_insert_unexpected_none_renders_the_type () =
  Alcotest.(check string)
    "rendered"
    "insert: into \"people\": attribute \"name\" expects string, got `none`"
    (Typecheck.render
       (Insert_unexpected_none
          { table_name = "people"; attribute_name = "name"; expected = String }))

let test_insert_of_a_wrong_value_from_a_row_literal_reports_its_type () =
  Alcotest.(check error_list_testable)
    "name: 1"
    [
      Insert_kind_mismatch
        {
          table_name = "people";
          attribute_name = "name";
          expected = String;
          actual = Int64;
        };
    ]
    (typecheck_errors ~schema:people_schema
       (insert_person
          [
            ("id", Scalar.Int64 2L);
            ("name", Scalar.Int64 1L);
            ("phone", Scalar.None);
          ]))

let one_attribute_literal kind value : Logical.t =
  Relation_literal
    {
      kind =
        {
          row_kind = [ { name = "phone"; kind; qualifier = None } ];
          refinements = [];
        };
      rows = [ [ value ] ];
    }

let test_relation_literal_takes_none_under_an_optional_type () =
  Alcotest.(check error_list_testable)
    "string?" []
    (typecheck_errors (one_attribute_literal (Optional String) Scalar.None))

let test_relation_literal_with_none_under_a_present_type_reports_it () =
  Alcotest.(check error_list_testable)
    "string"
    [
      Relation_literal_unexpected_none
        { row_index = 0; attribute_name = "phone"; expected = String };
    ]
    (typecheck_errors (one_attribute_literal String Scalar.None))

let test_relation_literal_unexpected_none_renders_the_type () =
  Alcotest.(check string)
    "rendered"
    "relation literal: row 0: attribute \"phone\" expects string, got `none`"
    (Typecheck.render
       (Relation_literal_unexpected_none
          { row_index = 0; attribute_name = "phone"; expected = String }))

let test_restrict_with_non_bool_predicate_reports_structured_error () =
  (* A bare [Attribute_reference "id"] predicate evaluates to Int64; the predicate
     position requires Bool. *)
  let predicate : Logical.t Expression.t =
    Attribute_reference { qualifier = None; name = "id" }
  in
  let plan : Logical.t =
    Restrict
      { input = two_attribute_literal; predicate; written_as = "restrict" }
  in
  let expected : Typecheck.error list =
    [
      Predicate_not_boolean
        { written_as = "restrict"; expression = predicate; actual_kind = Int64 };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Predicate_not_boolean error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured predicate kind" expected errors

let test_predicate_not_boolean_renders_with_operator_prefix () =
  let error : Typecheck.error =
    Predicate_not_boolean
      {
        written_as = "restrict";
        expression = Attribute_reference { qualifier = None; name = "id" };
        actual_kind = Int64;
      }
  in
  Alcotest.(check string)
    "rendered predicate-kind error"
    "restrict: expected a bool, got `id` (int64)" (Typecheck.render error)

let test_restrict_with_non_bool_and_operand_reports_structured_error () =
  (* And requires Bool on both sides; supplying [id] (Int64) on the left
     and a Bool literal on the right fires one [Boolean_operand_required]. *)
  let left_operand : Logical.t Expression.t =
    Attribute_reference { qualifier = None; name = "id" }
  in
  let predicate : Logical.t Expression.t =
    And (left_operand, Literal (Scalar.Bool true))
  in
  let plan : Logical.t =
    Restrict
      { input = two_attribute_literal; predicate; written_as = "restrict" }
  in
  let expected : Typecheck.error list =
    [
      Boolean_operand_required
        {
          written_as = "restrict";
          logical_operator = "and";
          operand = left_operand;
          operand_kind = Int64;
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Boolean_operand_required error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured and-operand kind" expected errors

let test_boolean_operand_required_and_renders_with_operator_prefix () =
  let error : Typecheck.error =
    Boolean_operand_required
      {
        written_as = "restrict";
        logical_operator = "and";
        operand = Attribute_reference { qualifier = None; name = "id" };
        operand_kind = Int64;
      }
  in
  Alcotest.(check string)
    "rendered and-operand error"
    "restrict: `and` requires bool operands: attribute \"id\" is int64"
    (Typecheck.render error)

let test_boolean_operand_required_puts_a_default_operator_in_backticks () =
  let error : Typecheck.error =
    Boolean_operand_required
      {
        written_as = "restrict";
        logical_operator = "and";
        operand =
          Default
            {
              value = Attribute_reference { qualifier = None; name = "age" };
              default = Literal (Scalar.Int64 0L);
            };
        operand_kind = Int64;
      }
  in
  Alcotest.(check string)
    "rendered default operand"
    "restrict: `and` requires bool operands: `??` expression is int64"
    (Typecheck.render error)

let test_restrict_with_non_bool_not_operand_reports_structured_error () =
  let operand : Logical.t Expression.t =
    Attribute_reference { qualifier = None; name = "id" }
  in
  let predicate : Logical.t Expression.t = Not operand in
  let plan : Logical.t =
    Restrict
      { input = two_attribute_literal; predicate; written_as = "restrict" }
  in
  let expected : Typecheck.error list =
    [
      Boolean_operand_required
        {
          written_as = "restrict";
          logical_operator = "not";
          operand;
          operand_kind = Int64;
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Boolean_operand_required error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured not-operand kind" expected errors

let test_boolean_operand_required_not_renders_with_operator_prefix () =
  let error : Typecheck.error =
    Boolean_operand_required
      {
        written_as = "restrict";
        logical_operator = "not";
        operand = Attribute_reference { qualifier = None; name = "id" };
        operand_kind = Int64;
      }
  in
  Alcotest.(check string)
    "rendered not-operand error"
    "restrict: `not` requires a bool operand: attribute \"id\" is int64"
    (Typecheck.render error)

let test_boolean_operand_on_an_optional_bool_renders_a_hint () =
  let render logical_operator =
    Typecheck.render
      (Boolean_operand_required
         {
           written_as = "restrict";
           logical_operator;
           operand = Attribute_reference { qualifier = None; name = "active" };
           operand_kind = Optional Bool;
         })
  in
  Alcotest.(check (list string))
    "rendered"
    [
      "restrict: `not` requires a bool operand: attribute \"active\" is bool?; \
       give a default with `??` first";
      "restrict: `and` requires bool operands: attribute \"active\" is bool?; \
       give a default with `??` first";
    ]
    [ render "not"; render "and" ]

let test_project_with_unresolved_attribute_reports_structured_error () =
  let plan : Logical.t =
    Project
      {
        input = two_attribute_literal;
        entries = projection_entries [ { qualifier = None; name = "missing" } ];
        written_as = "project";
      }
  in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "missing" };
          scope = [ two_attribute_row_kind ];
          written_as = "project";
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured unresolved project" expected errors

let test_project_emits_one_error_per_unresolved_attribute () =
  let plan : Logical.t =
    Project
      {
        input = two_attribute_literal;
        entries =
          projection_entries
            [
              { qualifier = None; name = "id" };
              { qualifier = None; name = "missing_one" };
              { qualifier = None; name = "missing_two" };
            ];
        written_as = "project";
      }
  in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "missing_one" };
          scope = [ two_attribute_row_kind ];
          written_as = "project";
        };
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "missing_two" };
          scope = [ two_attribute_row_kind ];
          written_as = "project";
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected two Unresolved_attribute errors"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "two structured errors" expected errors

let test_project_with_duplicate_attribute_reports_structured_error () =
  let plan : Logical.t =
    Project
      {
        input = two_attribute_literal;
        entries =
          projection_entries
            [
              { qualifier = None; name = "id" };
              { qualifier = None; name = "id" };
            ];
        written_as = "project";
      }
  in
  let expected : Typecheck.error list =
    [
      Projection_repeated_attribute
        {
          written_as = "project";
          attribute_reference = { qualifier = None; name = "id" };
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Projection_repeated_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured duplicate" expected errors

(* [orders] projected to [entries]. *)
let project_orders entries : Logical.t =
  Project
    {
      input = Scan { table_name = "orders"; written_as = "scan" };
      entries;
      written_as = "project";
    }

let test_project_accepts_every_attribute_of_a_qualifier () =
  let plan = project_orders [ Every_attribute_of "orders" ] in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok result -> Alcotest.(check logical_testable) "plan unchanged" plan result
  | Error errors ->
      Alcotest.failf "expected no errors, got %s"
        (String.concat " | " (List.map Typecheck.render errors))

let test_project_reports_a_qualifier_that_matches_nothing () =
  let plan = project_orders [ Every_attribute_of "nosuch" ] in
  let expected : Typecheck.error list =
    [
      Projection_unmatched_qualifier
        { written_as = "project"; qualifier = "nosuch" };
    ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected a Projection_unmatched_qualifier error"
  | Error errors ->
      Alcotest.(check error_list_testable) "structured" expected errors

let test_renders_a_qualifier_that_matches_nothing () =
  let error : Typecheck.error =
    Projection_unmatched_qualifier
      { written_as = "select"; qualifier = "nosuch" }
  in
  Alcotest.(check string)
    "rendered" "select: `nosuch.*` matches no attribute"
    (Typecheck.render error)

let test_project_reports_an_attribute_repeated_by_a_qualifier () =
  let plan =
    project_orders
      [
        Every_attribute_of "orders";
        Item { reference = { qualifier = None; name = "id" }; new_name = None };
      ]
  in
  let expected : Typecheck.error list =
    [
      Projection_repeated_attribute
        {
          written_as = "project";
          attribute_reference = { qualifier = Some "orders"; name = "id" };
        };
    ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected a Projection_repeated_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable) "structured" expected errors

let test_project_allows_one_attribute_under_two_names () =
  let plan : Logical.t =
    Project
      {
        input = two_attribute_literal;
        entries =
          [
            Item
              { reference = { qualifier = None; name = "id" }; new_name = None };
            Item
              {
                reference = { qualifier = None; name = "id" };
                new_name = Some "other";
              };
          ];
        written_as = "project";
      }
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got %s"
        (String.concat "; " (List.map Typecheck.render errors))

let test_project_rename_onto_another_attribute_reports_duplicate () =
  let plan : Logical.t =
    Project
      {
        input = two_attribute_literal;
        entries =
          [
            Item
              { reference = { qualifier = None; name = "id" }; new_name = None };
            Item
              {
                reference = { qualifier = None; name = "description" };
                new_name = Some "id";
              };
          ];
        written_as = "project";
      }
  in
  let expected : Typecheck.error list =
    [
      Projection_repeated_attribute
        {
          written_as = "project";
          attribute_reference = { qualifier = None; name = "id" };
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Projection_repeated_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured duplicate" expected errors

let test_projection_duplicate_renders_with_project_prefix () =
  let error : Typecheck.error =
    Projection_repeated_attribute
      {
        written_as = "project";
        attribute_reference = { qualifier = None; name = "id" };
      }
  in
  Alcotest.(check string)
    "rendered duplicate" "project: attribute \"id\" appears twice"
    (Typecheck.render error)

let test_project_unknown_attribute_renders_with_project_prefix () =
  let error : Typecheck.error =
    Unresolved_attribute
      {
        attribute_reference = { qualifier = None; name = "missing" };
        scope = [ two_attribute_row_kind ];
        written_as = "project";
      }
  in
  Alcotest.(check string)
    "rendered project unknown" "project: unknown attribute \"missing\""
    (Typecheck.render error)

let test_relation_literal_with_kind_mismatch_reports_structured_error () =
  (* The declared kind says [(id: int64)] but the lone row supplies a string,
     which Typecheck catches per-cell. *)
  let kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
      refinements = [];
    }
  in
  let plan : Logical.t =
    Relation_literal { kind; rows = [ [ Scalar.String "oops" ] ] }
  in
  let expected : Typecheck.error list =
    [
      Relation_literal_kind_mismatch
        {
          row_index = 0;
          attribute_name = "id";
          expected = Scalar.Int64;
          actual = Scalar.String;
        };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Relation_literal_kind_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured relation literal kind mismatch" expected errors

let test_relation_literal_kind_mismatch_renders_with_relation_literal_prefix ()
    =
  let error : Typecheck.error =
    Relation_literal_kind_mismatch
      {
        row_index = 0;
        attribute_name = "id";
        expected = Scalar.Int64;
        actual = Scalar.String;
      }
  in
  Alcotest.(check string)
    "rendered relation literal kind mismatch"
    "relation literal: row 0: attribute \"id\" expects int64, got string"
    (Typecheck.render error)

let keyed_on_id : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
      ];
    refinements = [ Key [ row_attribute_reference "id" ] ];
  }

let test_relation_literal_with_a_repeated_key_reports_structured_error () =
  let plan : Logical.t =
    Relation_literal
      {
        kind = keyed_on_id;
        rows =
          [
            [ Scalar.Int64 1L; Scalar.String "Alice" ];
            [ Scalar.Int64 2L; Scalar.String "Bob" ];
            [ Scalar.Int64 1L; Scalar.String "Carol" ];
          ];
      }
  in
  let expected : Typecheck.error list =
    [
      Relation_literal_repeated_key
        { key = [ (row_attribute_reference "id", Scalar.Int64 1L) ] };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Relation_literal_repeated_key error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured repeated key" expected errors

let test_relation_literal_reports_each_repeated_key_once () =
  let plan : Logical.t =
    Relation_literal
      {
        kind = keyed_on_id;
        rows =
          [
            [ Scalar.Int64 1L; Scalar.String "Alice" ];
            [ Scalar.Int64 1L; Scalar.String "Bob" ];
            [ Scalar.Int64 1L; Scalar.String "Carol" ];
          ];
      }
  in
  let expected : Typecheck.error list =
    [
      Relation_literal_repeated_key
        { key = [ (row_attribute_reference "id", Scalar.Int64 1L) ] };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Relation_literal_repeated_key error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "one error for the key" expected errors

let test_relation_literal_repeated_key_renders_the_key () =
  let error : Typecheck.error =
    Relation_literal_repeated_key
      {
        key =
          [
            (row_attribute_reference "id", Scalar.Int64 1L);
            (row_attribute_reference "name", Scalar.String "Alice");
          ];
      }
  in
  Alcotest.(check string)
    "rendered repeated key"
    "relation literal: more than one row has id = 1, name = \"Alice\""
    (Typecheck.render error)

let test_relation_literal_with_distinct_keys_passes () =
  let plan : Logical.t =
    Relation_literal
      {
        kind = keyed_on_id;
        rows =
          [
            [ Scalar.Int64 1L; Scalar.String "Alice" ];
            [ Scalar.Int64 2L; Scalar.String "Alice" ];
          ];
      }
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got %s"
        (String.concat "; " (List.map Typecheck.render errors))

let test_relation_literal_with_an_unknown_key_attribute_reports_structured_error
    () =
  let plan : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
            refinements = [ Key [ row_attribute_reference "bogus" ] ];
          };
        rows = [ [ Scalar.Int64 1L ] ];
      }
  in
  let expected : Typecheck.error list =
    [ Relation_literal_unknown_key_attribute { attribute_name = "bogus" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ ->
      Alcotest.fail "expected a Relation_literal_unknown_key_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured unknown key attribute" expected errors

let test_relation_literal_unknown_key_attribute_renders_the_attribute () =
  let error : Typecheck.error =
    Relation_literal_unknown_key_attribute { attribute_name = "bogus" }
  in
  Alcotest.(check string)
    "rendered unknown key attribute"
    "relation literal: unknown key attribute \"bogus\"" (Typecheck.render error)

let test_requalify_over_scalar_input_reports_structured_error () =
  (* An [Expression] sits at the scalar rung. [Requalify] only makes sense
     on a relation or row input. *)
  let plan : Logical.t =
    Requalify
      { input = Expression (Literal (Scalar.Int64 42L)); qualifier = "t" }
  in
  let expected : Typecheck.error list =
    [ Requalify_input_wrong_rung { qualifier = "t"; actual = Scalar } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Requalify_input_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured requalify rung error" expected errors

let test_as_input_wrong_rung_renders_with_as_prefix () =
  let error : Typecheck.error =
    Requalify_input_wrong_rung { qualifier = "t"; actual = Scalar }
  in
  Alcotest.(check string)
    "rendered as rung error"
    "as: \"t\": expected a relation or row, got a scalar"
    (Typecheck.render error)

(* A literal with two attributes named [id], one qualified [a] and one
   qualified [b]. *)
let two_ids_literal : Logical.t =
  Relation_literal
    {
      kind =
        {
          row_kind =
            [
              { name = "id"; kind = Int64; qualifier = Some "a" };
              { name = "id"; kind = Int64; qualifier = Some "b" };
            ];
          refinements = [];
        };
      rows = [ [ Scalar.Int64 1L; Scalar.Int64 2L ] ];
    }

let test_requalify_reports_a_repeated_bare_name () =
  let plan : Logical.t =
    Requalify { input = two_ids_literal; qualifier = "t" }
  in
  let expected : Typecheck.error list =
    [ Requalify_repeated_attribute { qualifier = "t"; attribute_name = "id" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Requalify_repeated_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured repeated attribute" expected errors

let test_requalify_repeated_attribute_renders () =
  Alcotest.(check string)
    "rendered repeated attribute"
    "as: \"t\": two attributes named \"id\"; project or rename one"
    (Typecheck.render
       (Requalify_repeated_attribute { qualifier = "t"; attribute_name = "id" }))

let test_attributes_resolve_under_the_new_qualifier () =
  let plan : Logical.t =
    Project
      {
        input = Requalify { input = two_attribute_literal; qualifier = "t" };
        entries = projection_entries [ { qualifier = Some "t"; name = "id" } ];
        written_as = "project";
      }
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got %s"
        (String.concat "; " (List.map Typecheck.render errors))

let test_insert_from_scalar_input_reports_structured_error () =
  let plan : Logical.t =
    Insert
      { table_name = "orders"; source = Expression (Literal (Scalar.Int64 9L)) }
  in
  let expected : Typecheck.error list =
    [ Insert_source_wrong_rung { table_name = "orders"; actual = Scalar } ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected an Insert_source_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured insert rung error" expected errors

(* An [Insert] of a row literal with [attribute_values], into [orders]. *)
let insert_row attribute_values : Logical.t =
  let attribute_value (name, value) : Row.attribute_reference * Scalar.value =
    ({ qualifier = None; name }, value)
  in
  Insert
    {
      table_name = "orders";
      source =
        Row_literal
          { attribute_values = List.map attribute_value attribute_values };
    }

let test_insert_accepts_a_row_with_the_target's_attributes () =
  let plan =
    insert_row
      [
        ("amount", Scalar.Int64 4L);
        ("id", Scalar.Int64 9L);
        ("description", Scalar.String "Pretzel");
      ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.fail (String.concat " | " (List.map Typecheck.render errors))

let test_insert_checks_a_row's_attributes () =
  let plan = insert_row [ ("id", Scalar.Int64 9L) ] in
  let expected : Typecheck.error list =
    [
      Insert_attribute_mismatch
        {
          table_name = "orders";
          missing = [ "description"; "amount" ];
          extra = [];
        };
    ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected an Insert_attribute_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable) "structured mismatch" expected errors

(* A one-attribute row literal, used as a non-relation input in the rung tests
   below. *)
let id_row_literal : Logical.t =
  Row_literal
    {
      attribute_values =
        [ ({ qualifier = None; name = "id" }, Scalar.Int64 9L) ];
    }

let test_restrict_over_row_input_reports_structured_error () =
  let plan : Logical.t =
    Restrict
      {
        input = id_row_literal;
        predicate = Literal (Scalar.Bool true);
        written_as = "restrict";
      }
  in
  let expected : Typecheck.error list =
    [ Operator_input_wrong_rung { written_as = "restrict"; actual = Row } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Operator_input_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured restrict rung error" expected errors

let test_restrict_over_type_literal_reports_a_kind_input () =
  let plan : Logical.t =
    Restrict
      {
        input =
          Relation_type_literal
            {
              row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
              refinements = [];
            };
        predicate = Literal (Scalar.Bool true);
        written_as = "restrict";
      }
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Operator_input_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "restrict over a type"
        [ Operator_input_wrong_rung { written_as = "restrict"; actual = Kind } ]
        errors

let test_restrict_input_wrong_rung_renders_with_restrict_prefix () =
  let error : Typecheck.error =
    Operator_input_wrong_rung { written_as = "restrict"; actual = Row }
  in
  Alcotest.(check string)
    "rendered restrict rung error"
    "restrict: expected a relation, got a row; wrap it in `[ ]` to make a \
     one-row relation"
    (Typecheck.render error)

let test_wrong_rung_error_calls_a_kind_a_type () =
  let error : Typecheck.error =
    Operator_input_wrong_rung { written_as = "restrict"; actual = Kind }
  in
  Alcotest.(check string)
    "rendered restrict rung error" "restrict: expected a relation, got a type"
    (Typecheck.render error)

let test_project_over_scalar_input_reports_structured_error () =
  let plan : Logical.t =
    Project
      {
        input = Expression (Literal (Scalar.Int64 42L));
        entries = projection_entries [ { qualifier = None; name = "id" } ];
        written_as = "project";
      }
  in
  let expected : Typecheck.error list =
    [ Operator_input_wrong_rung { written_as = "project"; actual = Scalar } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Operator_input_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured project rung error" expected errors

let test_project_input_wrong_rung_renders_with_project_prefix () =
  let error : Typecheck.error =
    Operator_input_wrong_rung { written_as = "project"; actual = Scalar }
  in
  Alcotest.(check string)
    "rendered project rung error" "project: expected a relation, got a scalar"
    (Typecheck.render error)

let test_cross_product_over_row_input_reports_structured_error () =
  let plan : Logical.t =
    Cross_product
      {
        left = id_row_literal;
        right = Scan { table_name = "orders"; written_as = "scan" };
        written_as = "cross";
      }
  in
  let expected : Typecheck.error list =
    [ Operator_input_wrong_rung { written_as = "cross"; actual = Row } ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected a Operator_input_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured cross product rung error" expected errors

let test_cross_product_input_wrong_rung_renders_with_cross_product_prefix () =
  let error : Typecheck.error =
    Operator_input_wrong_rung { written_as = "cross"; actual = Row }
  in
  Alcotest.(check string)
    "rendered cross product rung error"
    "cross: expected a relation, got a row; wrap it in `[ ]` to make a one-row \
     relation"
    (Typecheck.render error)

let test_cross_product_of_a_table_with_itself_reports_shared_attributes () =
  let plan : Logical.t =
    Cross_product
      {
        left = Scan { table_name = "orders"; written_as = "scan" };
        right = Scan { table_name = "orders"; written_as = "scan" };
        written_as = "cross";
      }
  in
  let expected : Typecheck.error list =
    [
      Cross_product_shared_attributes
        {
          written_as = "cross";
          attribute_names =
            [ "orders.id"; "orders.description"; "orders.amount" ];
        };
    ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected a Cross_product_shared_attributes error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "shared attributes error" expected errors

let test_cross_product_shared_attributes_renders_each_attribute () =
  let error : Typecheck.error =
    Cross_product_shared_attributes
      {
        written_as = "cross";
        attribute_names = [ "orders.id"; "orders.amount" ];
      }
  in
  Alcotest.(check string)
    "rendered shared attributes error"
    "cross: both sides have \"orders.id\", \"orders.amount\"; use `as` to give \
     one side another qualifier"
    (Typecheck.render error)

let test_join_over_row_input_reports_only_the_cross_product_error () =
  (* A join lowers to a [Restrict] over a [Cross_product]. The [Restrict]
     needs its input's kind to check the predicate, so this exercises the
     kind derivation over a cross product whose left side is a row. *)
  let plan : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = id_row_literal;
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate =
          Compare
            {
              left =
                Attribute_reference { qualifier = Some "orders"; name = "id" };
              operator = Equal;
              right = Literal (Scalar.Int64 1L);
            };
        written_as = "restrict";
      }
  in
  let expected : Typecheck.error list =
    [ Operator_input_wrong_rung { written_as = "cross"; actual = Row } ]
  in
  match Typecheck.typecheck ~schema:orders_schema plan with
  | Ok _ -> Alcotest.fail "expected a Operator_input_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the cross product rung error" expected errors

let test_create_table_seeded_from_row_input_reports_structured_error () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = id_row_literal;
      }
  in
  let expected : Typecheck.error list =
    [ Create_table_source_wrong_rung { table_name = "widgets"; actual = Row } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_source_wrong_rung"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured create table rung error" expected errors

let test_create_table_seeded_checks_the_source's_type () =
  let source : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
            refinements = [];
          };
        rows = [ [ Scalar.Int64 1L ] ];
      }
  in
  let plan : Logical.t =
    Create_table { generated_attribute = None; table_name = "widgets"; source }
  in
  let expected : Typecheck.error list =
    [ Create_table_no_key { table_name = "widgets" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_no_key"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured no-key error" expected errors

let test_create_table_seeded_skips_type_checks_when_the_source_has_errors () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Scan { table_name = "ghost"; written_as = "scan" };
      }
  in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "ghost" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the source's error" expected errors

let test_create_table_from_a_row_type_reports_a_row_type_source () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source =
          Row_type_literal [ { name = "id"; kind = Int64; qualifier = None } ];
      }
  in
  let expected : Typecheck.error list =
    [ Create_table_row_type_source { table_name = "widgets" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_row_type_source"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured row type error" expected errors

let test_create_table_row_type_source_renders_with_a_hint () =
  let error : Typecheck.error =
    Create_table_row_type_source { table_name = "widgets" }
  in
  Alcotest.(check string)
    "rendered row type error"
    "create: \"widgets\": expected a relation type, got a row type; wrap it in \
     `[ ]`"
    (Typecheck.render error)

let test_create_table_from_a_qualified_source_matches_bare_names () =
  let source : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [
                { name = "id"; kind = Int64; qualifier = Some "users" };
                { name = "id"; kind = Int64; qualifier = Some "orders" };
              ];
            refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
          };
        rows = [];
      }
  in
  let plan : Logical.t =
    Create_table { generated_attribute = None; table_name = "widgets"; source }
  in
  let expected : Typecheck.error list =
    [
      Create_table_repeated_attribute
        { table_name = "widgets"; attribute_name = "id" };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_repeated_attribute"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured repeated attribute" expected errors

let test_create_table_seeded_source_wrong_rung_renders_with_create_table_prefix
    () =
  let error : Typecheck.error =
    Create_table_source_wrong_rung { table_name = "widgets"; actual = Row }
  in
  Alcotest.(check string)
    "rendered create table rung error"
    "create: \"widgets\": expected a relation, got a row; wrap it in `[ ]` to \
     make a one-row relation"
    (Typecheck.render error)

let test_insert_source_wrong_rung_renders_with_insert_prefix () =
  let error : Typecheck.error =
    Insert_source_wrong_rung { table_name = "orders"; actual = Scalar }
  in
  Alcotest.(check string)
    "rendered insert rung error"
    "insert: into \"orders\": expected a relation or row, got a scalar"
    (Typecheck.render error)

let test_restrict_ambiguous_bare_renders_with_match_list () =
  let error : Typecheck.error =
    Unresolved_attribute
      {
        attribute_reference = { qualifier = None; name = "id" };
        scope =
          [
            [
              { name = "id"; kind = Int64; qualifier = Some "left" };
              { name = "id"; kind = Int64; qualifier = Some "right" };
            ];
          ];
        written_as = "restrict";
      }
  in
  Alcotest.(check string)
    "rendered ambiguous" "restrict: ambiguous: \"left.id\" or \"right.id\""
    (Typecheck.render error)

let test_unresolved_attribute_in_an_enclosing_row_renders_the_qualify_hint () =
  let enclosing_row_kind : Row.kind =
    [ { name = "email"; kind = String; qualifier = Some "users" } ]
  in
  let error : Typecheck.error =
    Unresolved_attribute
      {
        attribute_reference = { qualifier = None; name = "email" };
        scope = [ two_attribute_row_kind; enclosing_row_kind ];
        written_as = "restrict";
      }
  in
  Alcotest.(check string)
    "rendered qualify hint"
    "restrict: unknown attribute \"email\"; qualify it to refer to an \
     enclosing row"
    (Typecheck.render error)

let users_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "users" };
    { name = "email"; kind = String; qualifier = Some "users" };
  ]

let purchases_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "purchases" };
    { name = "user_id"; kind = Int64; qualifier = Some "purchases" };
  ]

let users_and_purchases_schema : Schema.t =
  schema_of_kinds
    [
      ("users", { row_kind = users_row_kind; refinements = [] });
      ("purchases", { row_kind = purchases_row_kind; refinements = [] });
    ]

(* [users | restrict exists(subquery)]. *)
let users_where_exists subquery : Logical.t =
  Restrict
    {
      input = Scan { table_name = "users"; written_as = "scan" };
      predicate = Exists subquery;
      written_as = "restrict";
    }

(* [purchases | restrict <reference> = users.id]. *)
let purchases_matching_users_id reference : Logical.t =
  Restrict
    {
      input = Scan { table_name = "purchases"; written_as = "scan" };
      predicate =
        Compare
          {
            left = Attribute_reference reference;
            operator = Equal;
            right =
              Attribute_reference { qualifier = Some "users"; name = "id" };
          };
      written_as = "restrict";
    }

let test_exists_subquery_resolves_a_qualified_name_in_an_enclosing_row () =
  let plan =
    users_where_exists
      (purchases_matching_users_id
         { qualifier = Some "purchases"; name = "user_id" })
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got: %s"
        (String.concat " | " (List.map Typecheck.render errors))

let test_exists_subquery_reports_a_bare_name_against_the_whole_scope () =
  let plan =
    users_where_exists
      (purchases_matching_users_id { qualifier = None; name = "email" })
  in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "email" };
          scope = [ purchases_row_kind; users_row_kind ];
          written_as = "restrict";
        };
    ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable) "whole scope" expected errors

let test_exists_reports_errors_inside_its_subquery () =
  let plan =
    users_where_exists (Scan { table_name = "missing"; written_as = "scan" })
  in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "missing" } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable) "subquery error" expected errors

let test_exists_over_a_row_reports_structured_error () =
  let plan = users_where_exists id_row_literal in
  let expected : Typecheck.error list =
    [ Subquery_wrong_rung { written_as = "exists"; actual = Row } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Subquery_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable) "exists rung error" expected errors

let test_exists_input_wrong_rung_renders_with_exists_prefix () =
  let error : Typecheck.error =
    Subquery_wrong_rung { written_as = "exists"; actual = Row }
  in
  Alcotest.(check string)
    "rendered exists rung error"
    "exists: expected a relation, got a row; wrap it in `[ ]` to make a \
     one-row relation"
    (Typecheck.render error)

let test_exists_over_a_drop_reports_a_write () =
  let plan = users_where_exists (Drop_table { table_name = "purchases" }) in
  let expected : Typecheck.error list =
    [ Subquery_writes { written_as = "exists" } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Subquery_writes error"
  | Error errors ->
      Alcotest.(check error_list_testable) "exists write" expected errors

let test_exists_subquery_writes_renders_with_exists_prefix () =
  Alcotest.(check string)
    "rendered exists write error"
    "exists: a subquery can't insert, create or drop"
    (Typecheck.render (Subquery_writes { written_as = "exists" }))

(* [users | restrict <value> in (subquery)]. *)
let users_where_in ~value subquery : Logical.t =
  Restrict
    {
      input = Scan { table_name = "users"; written_as = "scan" };
      predicate = In { value; subquery };
      written_as = "restrict";
    }

(* [purchases | project <name>], a one-attribute subquery. *)
let purchases_projected name : Logical.t =
  Project
    {
      input = Scan { table_name = "purchases"; written_as = "scan" };
      entries =
        [ Item { reference = { qualifier = None; name }; new_name = None } ];
      written_as = "project";
    }

let test_in_looking_for_none_among_present_values_reports_it () =
  Alcotest.(check error_list_testable)
    "none in"
    [
      Compare_present_with_none
        {
          written_as = "in";
          expression =
            Attribute_reference { qualifier = None; name = "user_id" };
          kind = Int64;
        };
    ]
    (typecheck_errors ~schema:users_and_purchases_schema
       (users_where_in ~value:(Literal Scalar.None)
          (purchases_projected "user_id")))

let test_in_over_a_drop_reports_a_write_naming_in () =
  let plan =
    users_where_in
      ~value:(Attribute_reference { qualifier = None; name = "id" })
      (Drop_table { table_name = "purchases" })
  in
  let expected : Typecheck.error list =
    [ Subquery_writes { written_as = "in" } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Subquery_writes error"
  | Error errors ->
      Alcotest.(check error_list_testable) "in write" expected errors

let test_in_reports_an_unknown_attribute_in_its_value () =
  let plan =
    users_where_in
      ~value:(Attribute_reference { qualifier = None; name = "bogus" })
      (purchases_projected "user_id")
  in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "bogus" };
          scope = [ users_row_kind ];
          written_as = "restrict";
        };
    ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable) "value error" expected errors

let test_in_accepts_a_one_attribute_subquery_of_a_matching_type () =
  let plan =
    users_where_in
      ~value:(Attribute_reference { qualifier = None; name = "id" })
      (purchases_projected "user_id")
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got: %s"
        (String.concat " | " (List.map Typecheck.render errors))

let test_in_reports_a_subquery_with_two_attributes () =
  let plan =
    users_where_in
      ~value:(Attribute_reference { qualifier = None; name = "id" })
      (Scan { table_name = "purchases"; written_as = "scan" })
  in
  let expected : Typecheck.error list =
    [ Subquery_attribute_count { written_as = "in"; count = 2 } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Subquery_attribute_count error"
  | Error errors ->
      Alcotest.(check error_list_testable) "attribute count" expected errors

let test_in_attribute_count_renders_with_in_prefix () =
  Alcotest.(check string)
    "rendered attribute count error"
    "in: expected a subquery with one attribute, got 2"
    (Typecheck.render
       (Subquery_attribute_count { written_as = "in"; count = 2 }))

let test_in_reports_a_value_of_another_type () =
  let value : Logical.t Expression.t =
    Attribute_reference { qualifier = None; name = "email" }
  in
  let plan = users_where_in ~value (purchases_projected "user_id") in
  let expected : Typecheck.error list =
    [
      In_kind_mismatch
        {
          value;
          value_kind = String;
          attribute_name = "user_id";
          attribute_kind = Int64;
        };
    ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an In_kind_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable) "kind mismatch" expected errors

let test_in_kind_mismatch_renders_with_in_prefix () =
  let error : Typecheck.error =
    In_kind_mismatch
      {
        value = Attribute_reference { qualifier = None; name = "name" };
        value_kind = String;
        attribute_name = "user_id";
        attribute_kind = Int64;
      }
  in
  Alcotest.(check string)
    "rendered kind mismatch"
    "in: can't look for `name` (string) among \"user_id\" (int64)"
    (Typecheck.render error)

let test_in_skips_its_own_checks_when_the_subquery_has_errors () =
  let plan =
    users_where_in
      ~value:(Attribute_reference { qualifier = None; name = "id" })
      (Scan { table_name = "missing"; written_as = "scan" })
  in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "missing" } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable) "subquery error only" expected errors

(* [users | restrict <name> = only(subquery)]. *)
let users_where_equals_only name subquery : Logical.t =
  Restrict
    {
      input = Scan { table_name = "users"; written_as = "scan" };
      predicate =
        Compare
          {
            left = Attribute_reference { qualifier = None; name };
            operator = Equal;
            right = Only subquery;
          };
      written_as = "restrict";
    }

let test_only_over_a_drop_reports_a_write_naming_only () =
  let plan =
    users_where_equals_only "id" (Drop_table { table_name = "purchases" })
  in
  let expected : Typecheck.error list =
    [ Subquery_writes { written_as = "only" } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Subquery_writes error"
  | Error errors ->
      Alcotest.(check error_list_testable) "only write" expected errors

let test_only_accepts_a_one_attribute_subquery () =
  let plan = users_where_equals_only "id" (purchases_projected "user_id") in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got: %s"
        (String.concat " | " (List.map Typecheck.render errors))

let test_only_reports_a_subquery_with_two_attributes () =
  let plan =
    users_where_equals_only "id"
      (Scan { table_name = "purchases"; written_as = "scan" })
  in
  let expected : Typecheck.error list =
    [ Subquery_attribute_count { written_as = "only"; count = 2 } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Subquery_attribute_count error"
  | Error errors ->
      Alcotest.(check error_list_testable) "attribute count" expected errors

let test_only_has_the_type_of_its_attribute () =
  let plan = users_where_equals_only "email" (purchases_projected "user_id") in
  let expected : Typecheck.error list =
    [
      Compare_kind_mismatch
        {
          written_as = "restrict";
          left = Attribute_reference { qualifier = None; name = "email" };
          left_kind = String;
          right = Only (purchases_projected "user_id");
          right_kind = Int64;
        };
    ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Compare_kind_mismatch error"
  | Error errors ->
      Alcotest.(check error_list_testable) "kind mismatch" expected errors

let test_only_skips_its_own_checks_when_the_subquery_has_errors () =
  let plan =
    users_where_equals_only "id"
      (Scan { table_name = "missing"; written_as = "scan" })
  in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "missing" } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable) "subquery error only" expected errors

(* [x = 1], where nothing is in scope for [x]. *)
let unknown_x_equals_one : Logical.t Expression.t =
  Compare
    {
      left = Attribute_reference { qualifier = None; name = "x" };
      operator = Equal;
      right = Literal (Int64 1L);
    }

let test_expression_accepts_a_comparison_of_literals () =
  let plan : Logical.t =
    Expression
      (Compare
         {
           left = Literal (Int64 1L);
           operator = Equal;
           right = Literal (Int64 1L);
         })
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got: %s"
        (String.concat " | " (List.map Typecheck.render errors))

let test_expression_has_no_attributes_in_scope () =
  let plan : Logical.t = Expression unknown_x_equals_one in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "x" };
          scope = [];
          written_as = "expression";
        };
    ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable) "unknown x" expected errors

let test_expression_unknown_attribute_renders_with_query_prefix () =
  let plan : Logical.t = Expression unknown_x_equals_one in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check (list string))
        "rendered unknown x"
        [ "expression: unknown attribute \"x\"" ]
        (List.map Typecheck.render errors)

let test_expression_checks_its_subqueries () =
  let plan : Logical.t =
    Expression (Only (Scan { table_name = "purchases"; written_as = "scan" }))
  in
  let expected : Typecheck.error list =
    [ Subquery_attribute_count { written_as = "only"; count = 2 } ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected a Subquery_attribute_count error"
  | Error errors ->
      Alcotest.(check error_list_testable) "attribute count" expected errors

let test_expression_of_unknown_type_is_still_a_scalar () =
  let plan : Logical.t =
    Requalify
      {
        input =
          Expression (Attribute_reference { qualifier = None; name = "x" });
        qualifier = "t";
      }
  in
  let expected : Typecheck.error list =
    [
      Unresolved_attribute
        {
          attribute_reference = { qualifier = None; name = "x" };
          scope = [];
          written_as = "expression";
        };
      Requalify_input_wrong_rung { qualifier = "t"; actual = Scalar };
    ]
  in
  match Typecheck.typecheck ~schema:users_and_purchases_schema plan with
  | Ok _ -> Alcotest.fail "expected errors"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "unknown x, then rung" expected errors

(* A well-formed two-attribute kind with a single-attribute key. The
   [Create_table]-from-a-type tests below build degraded variants of this. *)
let widgets_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
      ];
    refinements = [ Key [ row_attribute_reference "id" ] ];
  }

let test_create_table_empty_with_no_attributes_reports_structured_error () =
  let kind : Relation.kind =
    { row_kind = []; refinements = [ Key [ row_attribute_reference "id" ] ] }
  in
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal kind;
      }
  in
  let expected : Typecheck.error list =
    [ Create_table_no_attributes { table_name = "widgets" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_no_attributes error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured no-attributes" expected errors

let test_create_table_empty_no_attributes_renders_with_create_table_prefix () =
  let error : Typecheck.error =
    Create_table_no_attributes { table_name = "widgets" }
  in
  Alcotest.(check string)
    "rendered no-attributes" "create: \"widgets\": attribute list is empty"
    (Typecheck.render error)

let test_create_table_empty_with_duplicate_attribute_reports_structured_error ()
    =
  let kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "id"; kind = String; qualifier = None };
        ];
      refinements = [ Key [ row_attribute_reference "id" ] ];
    }
  in
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal kind;
      }
  in
  let expected : Typecheck.error list =
    [
      Create_table_repeated_attribute
        { table_name = "widgets"; attribute_name = "id" };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_repeated_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured duplicate attribute" expected errors

let test_create_table_empty_duplicate_attribute_renders_with_create_table_prefix
    () =
  let error : Typecheck.error =
    Create_table_repeated_attribute
      { table_name = "widgets"; attribute_name = "id" }
  in
  Alcotest.(check string)
    "rendered duplicate attribute"
    "create: \"widgets\": two attributes named \"id\"; project or rename one"
    (Typecheck.render error)

let test_create_table_empty_with_empty_key_reports_structured_error () =
  let kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
      refinements = [];
    }
  in
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal kind;
      }
  in
  let expected : Typecheck.error list =
    [ Create_table_no_key { table_name = "widgets" } ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_no_key error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured empty key" expected errors

let test_create_table_empty_key_empty_renders_with_create_table_prefix () =
  let error : Typecheck.error =
    Create_table_no_key { table_name = "widgets" }
  in
  Alcotest.(check string)
    "rendered no key"
    "create: \"widgets\": the type has no key; mark one attribute `key`"
    (Typecheck.render error)

let test_create_table_empty_with_unknown_key_attribute_reports_structured_error
    () =
  let kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
      refinements = [ Key [ row_attribute_reference "missing" ] ];
    }
  in
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal kind;
      }
  in
  let expected : Typecheck.error list =
    [
      Create_table_unknown_key_attribute
        { table_name = "widgets"; attribute_name = "missing" };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_unknown_key_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured unknown key attribute" expected errors

let test_create_table_empty_key_unknown_attribute_renders_with_create_table_prefix
    () =
  let error : Typecheck.error =
    Create_table_unknown_key_attribute
      { table_name = "widgets"; attribute_name = "missing" }
  in
  Alcotest.(check string)
    "rendered unknown key attribute"
    "create: \"widgets\": unknown key attribute \"missing\""
    (Typecheck.render error)

let test_create_table_empty_with_duplicate_key_attribute_reports_structured_error
    () =
  let kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "name"; kind = String; qualifier = None };
        ];
      refinements =
        [ Key [ row_attribute_reference "id"; row_attribute_reference "id" ] ];
    }
  in
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal kind;
      }
  in
  let expected : Typecheck.error list =
    [
      Create_table_repeated_key_attribute
        { table_name = "widgets"; attribute_name = "id" };
    ]
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> Alcotest.fail "expected a Create_table_repeated_key_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured duplicate key attribute" expected errors

let test_create_table_empty_key_duplicate_attribute_renders_with_create_table_prefix
    () =
  let error : Typecheck.error =
    Create_table_repeated_key_attribute
      { table_name = "widgets"; attribute_name = "id" }
  in
  Alcotest.(check string)
    "rendered duplicate key attribute"
    "create: \"widgets\": key attribute \"id\" appears twice"
    (Typecheck.render error)

let typecheck_create_errors (kind : Relation.kind) =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal kind;
      }
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> []
  | Error errors -> errors

let test_create_table_with_a_composite_key_reports_it () =
  let kind =
    {
      widgets_kind with
      refinements =
        [ Key [ row_attribute_reference "id"; row_attribute_reference "name" ] ];
    }
  in
  Alcotest.(check error_list_testable)
    "structured composite key"
    [
      Create_table_composite_key
        { table_name = "widgets"; attribute_names = [ "id"; "name" ] };
    ]
    (typecheck_create_errors kind)

let test_create_table_composite_key_renders_its_attributes () =
  let error : Typecheck.error =
    Create_table_composite_key
      { table_name = "widgets"; attribute_names = [ "id"; "name" ] }
  in
  Alcotest.(check string)
    "rendered composite key"
    "create: \"widgets\": the key is \"id\", \"name\"; only a key of one \
     attribute is supported"
    (Typecheck.render error)

let test_create_table_with_a_string_key_reports_its_type () =
  let kind =
    {
      widgets_kind with
      refinements = [ Key [ row_attribute_reference "name" ] ];
    }
  in
  Alcotest.(check error_list_testable)
    "structured key type"
    [
      Create_table_unsupported_key_kind
        { table_name = "widgets"; attribute_name = "name"; kind = String };
    ]
    (typecheck_create_errors kind)

let test_create_table_unsupported_key_kind_renders_the_type () =
  let error : Typecheck.error =
    Create_table_unsupported_key_kind
      { table_name = "widgets"; attribute_name = "name"; kind = String }
  in
  Alcotest.(check string)
    "rendered key type"
    "create: \"widgets\": key \"name\" is string; only an int64 or uuid key is \
     supported"
    (Typecheck.render error)

let test_create_table_with_an_optional_key_reports_it () =
  let kind =
    {
      widgets_kind with
      row_kind =
        [
          { name = "id"; kind = Optional Int64; qualifier = None };
          { name = "name"; kind = String; qualifier = None };
        ];
    }
  in
  Alcotest.(check error_list_testable)
    "structured optional key"
    [
      Create_table_optional_key
        { table_name = "widgets"; attribute_name = "id"; kind = Optional Int64 };
    ]
    (typecheck_create_errors kind)

let test_create_table_optional_key_renders_the_type () =
  let error : Typecheck.error =
    Create_table_optional_key
      { table_name = "widgets"; attribute_name = "id"; kind = Optional Int64 }
  in
  Alcotest.(check string)
    "rendered optional key"
    "create: \"widgets\": key \"id\" is int64?; a stored key can't be optional"
    (Typecheck.render error)

let test_create_table_accepts_an_optional_attribute_outside_the_key () =
  let kind =
    {
      widgets_kind with
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "name"; kind = Optional String; qualifier = None };
        ];
    }
  in
  Alcotest.(check error_list_testable)
    "no errors" []
    (typecheck_create_errors kind)

let test_create_table_empty_with_well_formed_kind_passes () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "widgets";
        source = Relation_type_literal widgets_kind;
      }
  in
  match Typecheck.typecheck ~schema:empty_schema plan with
  | Ok _ -> ()
  | Error errors ->
      Alcotest.failf "expected no errors, got: %s"
        (String.concat " | " (List.map Typecheck.render errors))

(* [users | project <entries>], against [insert_schema]'s one-attribute
   [users]. *)
let users_projected entries : Logical.t =
  Project
    {
      input = Scan { table_name = "users"; written_as = "scan" };
      entries;
      written_as = "project";
    }

let unknown_attribute_projection =
  projection_entries [ { qualifier = None; name = "nosuch" } ]

(* [id, id as id]: both result attributes are [users.id]. *)
let duplicate_attribute_projection : Projection.entry list =
  [
    Item { reference = { qualifier = None; name = "id" }; new_name = None };
    Item { reference = { qualifier = None; name = "id" }; new_name = Some "id" };
  ]

(* [restrict users.id = 1] over [input]. *)
let restrict_users_id_is_one input : Logical.t =
  Restrict
    {
      input;
      predicate =
        Compare
          {
            left = Attribute_reference { qualifier = Some "users"; name = "id" };
            operator = Equal;
            right = Literal (Int64 1L);
          };
      written_as = "restrict";
    }

let unknown_attribute_error : Typecheck.error =
  Unresolved_attribute
    {
      attribute_reference = { qualifier = None; name = "nosuch" };
      scope = [ users_kind.row_kind ];
      written_as = "project";
    }

let test_restrict_over_a_project_of_an_unknown_attribute_reports_only_that () =
  let plan =
    restrict_users_id_is_one (users_projected unknown_attribute_projection)
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the project's error"
        [ unknown_attribute_error ]
        errors

let test_insert_from_a_project_of_an_unknown_attribute_reports_only_that () =
  let plan : Logical.t =
    Insert
      {
        table_name = "users";
        source = users_projected unknown_attribute_projection;
      }
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected an Unresolved_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the project's error"
        [ unknown_attribute_error ]
        errors

let test_restrict_over_a_project_with_duplicate_attributes_reports_only_that ()
    =
  let plan =
    restrict_users_id_is_one (users_projected duplicate_attribute_projection)
  in
  let expected : Typecheck.error list =
    [
      Projection_repeated_attribute
        {
          written_as = "project";
          attribute_reference = { qualifier = Some "users"; name = "id" };
        };
    ]
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected a Projection_repeated_attribute error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the project's error" expected errors

let test_cross_over_a_project_with_duplicate_attributes_does_not_crash () =
  let plan : Logical.t =
    restrict_users_id_is_one
      (Cross_product
         {
           left = Scan { table_name = "orders"; written_as = "scan" };
           right = users_projected duplicate_attribute_projection;
           written_as = "cross";
         })
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected a Projection_repeated_attribute error"
  | Error errors ->
      Alcotest.(check int) "one error, from the project" 1 (List.length errors)

let test_restrict_over_an_unknown_table_reports_only_that () =
  let plan =
    restrict_users_id_is_one
      (Scan { table_name = "ghost"; written_as = "scan" })
  in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "ghost" } ]
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the scan's error" expected errors

let test_project_over_an_unknown_table_reports_only_that () =
  let plan : Logical.t =
    Project
      {
        input = Scan { table_name = "ghost"; written_as = "scan" };
        entries = projection_entries [ { qualifier = None; name = "id" } ];
        written_as = "project";
      }
  in
  let expected : Typecheck.error list =
    [ Scan_unknown_table { written_as = "scan"; table_name = "ghost" } ]
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected an unknown table error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "only the scan's error" expected errors

let test_cross_with_a_row_on_the_right_reports_a_rung_error () =
  let plan : Logical.t =
    Cross_product
      {
        left = Scan { table_name = "users"; written_as = "scan" };
        right =
          Row_literal
            {
              attribute_values =
                [ ({ qualifier = None; name = "x" }, Int64 1L) ];
            };
        written_as = "cross";
      }
  in
  let expected : Typecheck.error list =
    [ Operator_input_wrong_rung { written_as = "cross"; actual = Row } ]
  in
  match Typecheck.typecheck ~schema:insert_schema plan with
  | Ok _ -> Alcotest.fail "expected a Operator_input_wrong_rung error"
  | Error errors ->
      Alcotest.(check error_list_testable)
        "structured rung error" expected errors

let () =
  Alcotest.run "typecheck"
    [
      ( "none",
        [
          Alcotest.test_case "compares an optional attribute with none" `Quick
            test_restrict_compares_an_optional_attribute_with_none;
          Alcotest.test_case "reports comparing a present attribute with none"
            `Quick
            test_restrict_comparing_a_present_attribute_with_none_reports_it;
          Alcotest.test_case "renders comparing a present value with none"
            `Quick test_compare_present_with_none_renders_the_type;
          Alcotest.test_case "reports comparing none with none" `Quick
            test_restrict_comparing_none_with_none_reports_it;
          Alcotest.test_case "renders none needing a type" `Quick
            test_none_needs_a_type_renders_a_hint;
          Alcotest.test_case "reports ordering an optional attribute with none"
            `Quick
            test_restrict_ordering_an_optional_attribute_with_none_reports_it;
          Alcotest.test_case "reports restrict on none alone" `Quick
            test_restrict_on_none_alone_reports_it;
          Alcotest.test_case "reports not none" `Quick test_not_none_reports_it;
          Alcotest.test_case "reports a query of none alone" `Quick
            test_a_query_of_none_alone_reports_it;
          Alcotest.test_case "reports restrict on an optional bool" `Quick
            test_restrict_on_an_optional_bool_reports_it;
          Alcotest.test_case "a predicate on a bool? renders a hint" `Quick
            test_predicate_on_an_optional_bool_renders_a_hint;
          Alcotest.test_case "a bool? operand renders a hint" `Quick
            test_boolean_operand_on_an_optional_bool_renders_a_hint;
          Alcotest.test_case "reports the type of a row literal with none"
            `Quick test_the_type_of_a_row_literal_with_none_reports_it;
          Alcotest.test_case "renders a row literal's none needing a type"
            `Quick test_row_literal_none_needs_a_type_renders_a_hint;
          Alcotest.test_case "inserts none into an optional attribute" `Quick
            test_insert_puts_none_into_an_optional_attribute;
          Alcotest.test_case "reports inserting none into a present attribute"
            `Quick test_insert_of_none_into_a_present_attribute_reports_it;
          Alcotest.test_case "renders inserting none into a present attribute"
            `Quick test_insert_unexpected_none_renders_the_type;
          Alcotest.test_case "reports a wrong value in an inserted row literal"
            `Quick
            test_insert_of_a_wrong_value_from_a_row_literal_reports_its_type;
          Alcotest.test_case
            "relation literal takes none under an optional type" `Quick
            test_relation_literal_takes_none_under_an_optional_type;
          Alcotest.test_case
            "reports none in a relation literal under a present type" `Quick
            test_relation_literal_with_none_under_a_present_type_reports_it;
          Alcotest.test_case
            "renders none in a relation literal under a present type" `Quick
            test_relation_literal_unexpected_none_renders_the_type;
          Alcotest.test_case "reports looking for none among present values"
            `Quick test_in_looking_for_none_among_present_values_reports_it;
        ] );
      ( "default",
        [
          Alcotest.test_case "compares a defaulted optional attribute" `Quick
            test_restrict_compares_a_defaulted_optional_attribute;
          Alcotest.test_case "a default of none keeps the optional type" `Quick
            test_a_default_of_none_keeps_the_optional_type;
          Alcotest.test_case "reports a default for a present value" `Quick
            test_a_default_for_a_present_value_reports_it;
          Alcotest.test_case "a default for a present value renders the type"
            `Quick test_a_default_for_present_value_renders_the_type;
          Alcotest.test_case "reports a default for none" `Quick
            test_a_default_for_none_reports_it;
          Alcotest.test_case "a default for none renders a hint" `Quick
            test_a_default_for_none_renders_a_hint;
          Alcotest.test_case "reports a default of the wrong type" `Quick
            test_a_default_of_the_wrong_type_reports_it;
          Alcotest.test_case "a default kind mismatch renders both types" `Quick
            test_a_default_kind_mismatch_renders_both_types;
          Alcotest.test_case "reports an unknown attribute inside a default"
            `Quick test_a_default_reports_an_unknown_attribute_inside_it;
        ] );
      ( "errors in an operator's input",
        [
          Alcotest.test_case
            "restrict over a project of an unknown attribute reports only that"
            `Quick
            test_restrict_over_a_project_of_an_unknown_attribute_reports_only_that;
          Alcotest.test_case
            "insert from a project of an unknown attribute reports only that"
            `Quick
            test_insert_from_a_project_of_an_unknown_attribute_reports_only_that;
          Alcotest.test_case
            "restrict over a project with duplicate attributes reports only \
             that"
            `Quick
            test_restrict_over_a_project_with_duplicate_attributes_reports_only_that;
          Alcotest.test_case
            "cross over a project with duplicate attributes doesn't crash"
            `Quick
            test_cross_over_a_project_with_duplicate_attributes_does_not_crash;
          Alcotest.test_case "restrict over an unknown table reports only that"
            `Quick test_restrict_over_an_unknown_table_reports_only_that;
          Alcotest.test_case "project over an unknown table reports only that"
            `Quick test_project_over_an_unknown_table_reports_only_that;
          Alcotest.test_case
            "cross with a row on the right reports a rung error" `Quick
            test_cross_with_a_row_on_the_right_reports_a_rung_error;
        ] );
      ( "no-op pass",
        [
          Alcotest.test_case "returns input unchanged" `Quick
            test_no_op_pass_returns_input_unchanged;
        ] );
      ( "insert attribute mismatch",
        [
          Alcotest.test_case "missing attributes produce a structured error"
            `Quick test_insert_with_missing_attributes_reports_structured_error;
          Alcotest.test_case "missing attributes render with Insert prefix"
            `Quick
            test_insert_with_missing_attributes_renders_with_insert_prefix;
          Alcotest.test_case "unknown attributes render with Insert prefix"
            `Quick
            test_insert_with_unknown_attributes_renders_with_insert_prefix;
          Alcotest.test_case "missing and unknown render together" `Quick
            test_insert_with_both_missing_and_unknown_renders_both_halves;
        ] );
      ( "insert attribute matching",
        [
          Alcotest.test_case "checks a scan source's attributes" `Quick
            test_insert_from_a_scan_checks_the_attributes;
          Alcotest.test_case "matches attributes by bare name" `Quick
            test_insert_matches_attributes_by_bare_name;
          Alcotest.test_case "a repeated bare name produces a structured error"
            `Quick
            test_insert_with_a_repeated_bare_name_reports_structured_error;
          Alcotest.test_case "repeated attribute renders with insert prefix"
            `Quick test_insert_repeated_attribute_renders_with_insert_prefix;
          Alcotest.test_case "skips attribute checks when the source has errors"
            `Quick test_insert_skips_attribute_checks_when_the_source_has_errors;
        ] );
      ( "unknown table",
        [
          Alcotest.test_case
            "Insert into an unknown table produces a structured error" `Quick
            test_insert_into_unknown_table_reports_structured_error;
          Alcotest.test_case "Insert unknown-table renders with Insert prefix"
            `Quick test_unknown_table_renders_with_insert_prefix;
          Alcotest.test_case "a query can't read a table it inserts into" `Quick
            test_a_query_can't_read_a_table_it_inserts_into;
          Alcotest.test_case
            "a query can read other tables and an insert's source" `Quick
            test_a_query_can_read_other_tables_and_an_insert's_source;
          Alcotest.test_case
            "Insert table-read-elsewhere renders with insert prefix" `Quick
            test_insert_table_read_elsewhere_renders_with_insert_prefix;
          Alcotest.test_case "a query can't use a table it drops" `Quick
            test_a_query_can't_use_a_table_it_drops;
          Alcotest.test_case "a query can use other tables beside a drop" `Quick
            test_a_query_can_use_other_tables_beside_a_drop;
          Alcotest.test_case
            "Drop table-used-elsewhere renders with drop prefix" `Quick
            test_drop_table_used_elsewhere_renders_with_drop_prefix;
          Alcotest.test_case "a query can't create a table twice" `Quick
            test_a_query_can't_create_a_table_twice;
          Alcotest.test_case "a query can create two tables" `Quick
            test_a_query_can_create_two_tables;
          Alcotest.test_case
            "Create table-used-elsewhere renders with create prefix" `Quick
            test_create_table_used_elsewhere_renders_with_create_prefix;
          Alcotest.test_case
            "Scan of an unknown table produces a structured error" `Quick
            test_scan_of_unknown_table_reports_structured_error;
          Alcotest.test_case "Scan unknown-table renders with Scan prefix"
            `Quick test_unknown_table_renders_with_scan_prefix;
          Alcotest.test_case
            "Drop of an unknown table produces a structured error" `Quick
            test_drop_of_unknown_table_reports_structured_error;
          Alcotest.test_case "Drop unknown-table renders with drop prefix"
            `Quick test_drop_unknown_table_renders_with_drop_prefix;
          Alcotest.test_case
            "Create of an existing table produces a structured error" `Quick
            test_create_of_existing_table_reports_structured_error;
          Alcotest.test_case "Create existing-table renders with create prefix"
            `Quick test_create_existing_table_renders_with_create_prefix;
        ] );
      ( "restrict unresolved attribute",
        [
          Alcotest.test_case "unknown attribute produces a structured error"
            `Quick
            test_restrict_with_unresolved_attribute_reports_structured_error;
          Alcotest.test_case "unknown attribute renders with Restrict prefix"
            `Quick test_restrict_unknown_attribute_renders_with_restrict_prefix;
          Alcotest.test_case "qualified unknown renders dotted" `Quick
            test_restrict_qualified_unknown_renders_dotted;
          Alcotest.test_case
            "ambiguous bare reference produces a structured error" `Quick
            test_restrict_with_ambiguous_bare_reference_reports_structured_error;
          Alcotest.test_case "ambiguous bare reference renders with match list"
            `Quick test_restrict_ambiguous_bare_renders_with_match_list;
          Alcotest.test_case
            "unresolved attribute in an enclosing row renders the qualify hint"
            `Quick
            test_unresolved_attribute_in_an_enclosing_row_renders_the_qualify_hint;
        ] );
      ( "exists",
        [
          Alcotest.test_case
            "a subquery resolves a qualified name in an enclosing row" `Quick
            test_exists_subquery_resolves_a_qualified_name_in_an_enclosing_row;
          Alcotest.test_case
            "a subquery reports a bare name against the whole scope" `Quick
            test_exists_subquery_reports_a_bare_name_against_the_whole_scope;
          Alcotest.test_case "reports errors inside its subquery" `Quick
            test_exists_reports_errors_inside_its_subquery;
          Alcotest.test_case "over a row produces a structured error" `Quick
            test_exists_over_a_row_reports_structured_error;
          Alcotest.test_case "rung error renders with exists prefix" `Quick
            test_exists_input_wrong_rung_renders_with_exists_prefix;
          Alcotest.test_case "over a drop reports a write" `Quick
            test_exists_over_a_drop_reports_a_write;
          Alcotest.test_case "write error renders with exists prefix" `Quick
            test_exists_subquery_writes_renders_with_exists_prefix;
        ] );
      ( "in",
        [
          Alcotest.test_case "over a drop reports a write naming in" `Quick
            test_in_over_a_drop_reports_a_write_naming_in;
          Alcotest.test_case "reports an unknown attribute in its value" `Quick
            test_in_reports_an_unknown_attribute_in_its_value;
          Alcotest.test_case
            "accepts a one-attribute subquery of the value's type" `Quick
            test_in_accepts_a_one_attribute_subquery_of_a_matching_type;
          Alcotest.test_case "reports a subquery with two attributes" `Quick
            test_in_reports_a_subquery_with_two_attributes;
          Alcotest.test_case "attribute count renders with in prefix" `Quick
            test_in_attribute_count_renders_with_in_prefix;
          Alcotest.test_case "reports a value of another type" `Quick
            test_in_reports_a_value_of_another_type;
          Alcotest.test_case "kind mismatch renders with in prefix" `Quick
            test_in_kind_mismatch_renders_with_in_prefix;
          Alcotest.test_case "skips its own checks when the subquery has errors"
            `Quick test_in_skips_its_own_checks_when_the_subquery_has_errors;
        ] );
      ( "only",
        [
          Alcotest.test_case "over a drop reports a write naming only" `Quick
            test_only_over_a_drop_reports_a_write_naming_only;
          Alcotest.test_case "accepts a one-attribute subquery" `Quick
            test_only_accepts_a_one_attribute_subquery;
          Alcotest.test_case "reports a subquery with two attributes" `Quick
            test_only_reports_a_subquery_with_two_attributes;
          Alcotest.test_case "has the type of its attribute" `Quick
            test_only_has_the_type_of_its_attribute;
          Alcotest.test_case "skips its own checks when the subquery has errors"
            `Quick test_only_skips_its_own_checks_when_the_subquery_has_errors;
        ] );
      ( "whole query expression",
        [
          Alcotest.test_case "accepts a comparison of literals" `Quick
            test_expression_accepts_a_comparison_of_literals;
          Alcotest.test_case "has no attributes in scope" `Quick
            test_expression_has_no_attributes_in_scope;
          Alcotest.test_case "unknown attribute renders with query prefix"
            `Quick test_expression_unknown_attribute_renders_with_query_prefix;
          Alcotest.test_case "checks its subqueries" `Quick
            test_expression_checks_its_subqueries;
          Alcotest.test_case "of unknown type is still a scalar" `Quick
            test_expression_of_unknown_type_is_still_a_scalar;
        ] );
      ( "project unresolved attribute",
        [
          Alcotest.test_case "unknown attribute produces a structured error"
            `Quick
            test_project_with_unresolved_attribute_reports_structured_error;
          Alcotest.test_case "every unresolved attribute produces its own error"
            `Quick test_project_emits_one_error_per_unresolved_attribute;
          Alcotest.test_case "unknown attribute renders with Project prefix"
            `Quick test_project_unknown_attribute_renders_with_project_prefix;
          Alcotest.test_case "duplicate attribute produces a structured error"
            `Quick
            test_project_with_duplicate_attribute_reports_structured_error;
          Alcotest.test_case "one attribute under two names is allowed" `Quick
            test_project_allows_one_attribute_under_two_names;
          Alcotest.test_case "project accepts every attribute of a qualifier"
            `Quick test_project_accepts_every_attribute_of_a_qualifier;
          Alcotest.test_case "project reports a qualifier that matches nothing"
            `Quick test_project_reports_a_qualifier_that_matches_nothing;
          Alcotest.test_case "renders a qualifier that matches nothing" `Quick
            test_renders_a_qualifier_that_matches_nothing;
          Alcotest.test_case
            "project reports an attribute repeated by a qualifier" `Quick
            test_project_reports_an_attribute_repeated_by_a_qualifier;
          Alcotest.test_case "a rename onto another attribute is a duplicate"
            `Quick test_project_rename_onto_another_attribute_reports_duplicate;
          Alcotest.test_case "duplicate attribute renders with Project prefix"
            `Quick test_projection_duplicate_renders_with_project_prefix;
        ] );
      ( "restrict compare kind validation",
        [
          Alcotest.test_case "kind mismatch produces a structured error" `Quick
            test_restrict_with_compare_kind_mismatch_reports_structured_error;
          Alcotest.test_case "kind mismatch renders with operator prefix" `Quick
            test_compare_kind_mismatch_renders_with_operator_prefix;
          Alcotest.test_case "ordering on Bool produces a structured error"
            `Quick test_restrict_with_ordering_on_bool_reports_structured_error;
          Alcotest.test_case "ordering error renders with operator prefix"
            `Quick test_ordering_on_bool_renders_with_operator_prefix;
          Alcotest.test_case "kind mismatch alone suppresses the ordering check"
            `Quick test_restrict_skips_ordering_check_when_kinds_disagree;
          Alcotest.test_case
            "compares an optional attribute with a value either way round"
            `Quick
            test_restrict_compares_an_optional_attribute_with_a_value_either_way;
          Alcotest.test_case
            "reports ordering an optional attribute on either side" `Quick
            test_restrict_ordering_an_optional_attribute_reports_its_type;
          Alcotest.test_case "renders ordering an optional type" `Quick
            test_ordering_on_an_optional_type_renders_the_type;
          Alcotest.test_case
            "inserts a present value into an optional attribute" `Quick
            test_insert_puts_a_present_value_into_an_optional_attribute;
          Alcotest.test_case
            "relation literal takes a present value under an optional type"
            `Quick
            test_relation_literal_takes_a_present_value_under_an_optional_type;
        ] );
      ( "restrict predicate kind",
        [
          Alcotest.test_case "non-Bool predicate produces a structured error"
            `Quick
            test_restrict_with_non_bool_predicate_reports_structured_error;
          Alcotest.test_case "predicate-kind error renders with operator prefix"
            `Quick test_predicate_not_boolean_renders_with_operator_prefix;
        ] );
      ( "boolean operand kind",
        [
          Alcotest.test_case "non-Bool and operand produces a structured error"
            `Quick
            test_restrict_with_non_bool_and_operand_reports_structured_error;
          Alcotest.test_case "and-operand error renders with operator prefix"
            `Quick
            test_boolean_operand_required_and_renders_with_operator_prefix;
          Alcotest.test_case "puts a default operator in backticks" `Quick
            test_boolean_operand_required_puts_a_default_operator_in_backticks;
          Alcotest.test_case "non-Bool not operand produces a structured error"
            `Quick
            test_restrict_with_non_bool_not_operand_reports_structured_error;
          Alcotest.test_case "not-operand error renders with operator prefix"
            `Quick
            test_boolean_operand_required_not_renders_with_operator_prefix;
        ] );
      ( "relation literal kind mismatch",
        [
          Alcotest.test_case "mismatched value kind produces a structured error"
            `Quick
            test_relation_literal_with_kind_mismatch_reports_structured_error;
          Alcotest.test_case
            "kind mismatch renders with Relation literal prefix" `Quick
            test_relation_literal_kind_mismatch_renders_with_relation_literal_prefix;
        ] );
      ( "relation literal keys",
        [
          Alcotest.test_case "a repeated key value produces a structured error"
            `Quick
            test_relation_literal_with_a_repeated_key_reports_structured_error;
          Alcotest.test_case "reports each repeated key once" `Quick
            test_relation_literal_reports_each_repeated_key_once;
          Alcotest.test_case "a repeated key error renders the key" `Quick
            test_relation_literal_repeated_key_renders_the_key;
          Alcotest.test_case "distinct key values pass" `Quick
            test_relation_literal_with_distinct_keys_passes;
          Alcotest.test_case
            "an unknown key attribute produces a structured error" `Quick
            test_relation_literal_with_an_unknown_key_attribute_reports_structured_error;
          Alcotest.test_case
            "an unknown key attribute error renders the attribute" `Quick
            test_relation_literal_unknown_key_attribute_renders_the_attribute;
        ] );
      ( "operator-shape preconditions",
        [
          Alcotest.test_case
            "Requalify over scalar input produces a structured error" `Quick
            test_requalify_over_scalar_input_reports_structured_error;
          Alcotest.test_case "as rung error renders with an as prefix" `Quick
            test_as_input_wrong_rung_renders_with_as_prefix;
          Alcotest.test_case "requalify reports a repeated bare name" `Quick
            test_requalify_reports_a_repeated_bare_name;
          Alcotest.test_case "requalify repeated attribute renders" `Quick
            test_requalify_repeated_attribute_renders;
          Alcotest.test_case "attributes resolve under the new qualifier" `Quick
            test_attributes_resolve_under_the_new_qualifier;
          Alcotest.test_case
            "Insert from a scalar input produces a structured error" `Quick
            test_insert_from_scalar_input_reports_structured_error;
          Alcotest.test_case "Insert accepts a row with the target's attributes"
            `Quick test_insert_accepts_a_row_with_the_target's_attributes;
          Alcotest.test_case "Insert checks a row's attributes" `Quick
            test_insert_checks_a_row's_attributes;
          Alcotest.test_case "Insert rung error renders with Insert prefix"
            `Quick test_insert_source_wrong_rung_renders_with_insert_prefix;
          Alcotest.test_case
            "Restrict over a row input produces a structured error" `Quick
            test_restrict_over_row_input_reports_structured_error;
          Alcotest.test_case "Restrict over a type literal reports a type input"
            `Quick test_restrict_over_type_literal_reports_a_kind_input;
          Alcotest.test_case "Restrict rung error renders with Restrict prefix"
            `Quick test_restrict_input_wrong_rung_renders_with_restrict_prefix;
          Alcotest.test_case "wrong-rung error calls a kind a type" `Quick
            test_wrong_rung_error_calls_a_kind_a_type;
          Alcotest.test_case
            "Project over a scalar input produces a structured error" `Quick
            test_project_over_scalar_input_reports_structured_error;
          Alcotest.test_case "Project rung error renders with Project prefix"
            `Quick test_project_input_wrong_rung_renders_with_project_prefix;
          Alcotest.test_case
            "Cross product over a row input produces a structured error" `Quick
            test_cross_product_over_row_input_reports_structured_error;
          Alcotest.test_case
            "Cross product rung error renders with cross prefix" `Quick
            test_cross_product_input_wrong_rung_renders_with_cross_product_prefix;
          Alcotest.test_case
            "Cross product of a table with itself reports the shared attributes"
            `Quick
            test_cross_product_of_a_table_with_itself_reports_shared_attributes;
          Alcotest.test_case
            "Cross product shared attributes error lists each one" `Quick
            test_cross_product_shared_attributes_renders_each_attribute;
          Alcotest.test_case
            "Join over a row input reports only the cross product error" `Quick
            test_join_over_row_input_reports_only_the_cross_product_error;
          Alcotest.test_case
            "Create table from a row input produces a structured error" `Quick
            test_create_table_seeded_from_row_input_reports_structured_error;
          Alcotest.test_case "Create table seeded checks the source's type"
            `Quick test_create_table_seeded_checks_the_source's_type;
          Alcotest.test_case
            "Create table seeded skips type checks when the source has errors"
            `Quick
            test_create_table_seeded_skips_type_checks_when_the_source_has_errors;
          Alcotest.test_case "Create table from a row type reports the row type"
            `Quick test_create_table_from_a_row_type_reports_a_row_type_source;
          Alcotest.test_case "Create table row type error renders with a hint"
            `Quick test_create_table_row_type_source_renders_with_a_hint;
          Alcotest.test_case
            "Create table from a qualified source matches bare names" `Quick
            test_create_table_from_a_qualified_source_matches_bare_names;
          Alcotest.test_case
            "Create table rung error renders with Create table prefix" `Quick
            test_create_table_seeded_source_wrong_rung_renders_with_create_table_prefix;
        ] );
      ( "insert kind mismatch",
        [
          Alcotest.test_case "mismatched value kind produces a structured error"
            `Quick test_insert_with_kind_mismatch_reports_structured_error;
          Alcotest.test_case "kind mismatch renders with Insert prefix" `Quick
            test_insert_kind_mismatch_renders_with_insert_prefix;
        ] );
      ( "create table empty static-shape checks",
        [
          Alcotest.test_case "empty attribute list produces a structured error"
            `Quick
            test_create_table_empty_with_no_attributes_reports_structured_error;
          Alcotest.test_case
            "empty attribute list renders with Create table prefix" `Quick
            test_create_table_empty_no_attributes_renders_with_create_table_prefix;
          Alcotest.test_case "duplicate attribute produces a structured error"
            `Quick
            test_create_table_empty_with_duplicate_attribute_reports_structured_error;
          Alcotest.test_case
            "duplicate attribute renders with Create table prefix" `Quick
            test_create_table_empty_duplicate_attribute_renders_with_create_table_prefix;
          Alcotest.test_case "empty key produces a structured error" `Quick
            test_create_table_empty_with_empty_key_reports_structured_error;
          Alcotest.test_case "empty key renders with Create table prefix" `Quick
            test_create_table_empty_key_empty_renders_with_create_table_prefix;
          Alcotest.test_case "unknown key attribute produces a structured error"
            `Quick
            test_create_table_empty_with_unknown_key_attribute_reports_structured_error;
          Alcotest.test_case
            "unknown key attribute renders with Create table prefix" `Quick
            test_create_table_empty_key_unknown_attribute_renders_with_create_table_prefix;
          Alcotest.test_case
            "duplicate key attribute produces a structured error" `Quick
            test_create_table_empty_with_duplicate_key_attribute_reports_structured_error;
          Alcotest.test_case
            "duplicate key attribute renders with Create table prefix" `Quick
            test_create_table_empty_key_duplicate_attribute_renders_with_create_table_prefix;
          Alcotest.test_case "composite key produces a structured error" `Quick
            test_create_table_with_a_composite_key_reports_it;
          Alcotest.test_case "composite key renders its attributes" `Quick
            test_create_table_composite_key_renders_its_attributes;
          Alcotest.test_case "string key produces a structured error" `Quick
            test_create_table_with_a_string_key_reports_its_type;
          Alcotest.test_case "unsupported key type renders the type" `Quick
            test_create_table_unsupported_key_kind_renders_the_type;
          Alcotest.test_case "reports an optional key" `Quick
            test_create_table_with_an_optional_key_reports_it;
          Alcotest.test_case "renders an optional key" `Quick
            test_create_table_optional_key_renders_the_type;
          Alcotest.test_case "accepts an optional attribute outside the key"
            `Quick
            test_create_table_accepts_an_optional_attribute_outside_the_key;
          Alcotest.test_case "well-formed kind passes" `Quick
            test_create_table_empty_with_well_formed_kind_passes;
        ] );
    ]
