(** Tests for [Translate]'s [Key_lookup] rewrite.

    The rewrite folds [Restrict (Scan t, key = K)] into a single
    {!Physical.Key_lookup} when the catalog says [t] has a key, and the
    predicate's conjuncts equate each of its attributes with a literal. A
    [Requalify] over the [Scan] stays, above the lookup, and its qualifier
    replaces the table's name in those equalities. Any other conjuncts go in a
    [Filter] above both. Every other shape falls through to a [Filter] over the
    [Full_scan].

    Each test builds its own in-test catalog so the unit tests don't need a live
    LMDB environment; a single end-to-end pipeline test threads through the real
    fixture catalog to confirm the rewrite plus eval produce the expected row.
*)

open Dovetail_plan
open Test_helpers
open Dovetail_core
module Execution = Dovetail_execution
module Storage = Dovetail_storage

(* A users kind with a single int64 key. Matches what
   [Fixture.users_kind] writes, but rebuilt in-test so the unit tests
   don't need a live LMDB environment. *)
let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "users" };
        { name = "name"; kind = String; qualifier = Some "users" };
        { name = "email"; kind = String; qualifier = Some "users" };
        { name = "active"; kind = Bool; qualifier = Some "users" };
      ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

(* A catalog that knows only about [users] with the standard kind. Tests
   that aim to exercise the rewrite on a real key use this. *)
let users_catalog table_name =
  if table_name = "users" then Some users_kind else None

(* Build a catalog that returns [kind] for table "users" and [None]
   elsewhere. Used in the negative-precondition cases below where the
   kind has the wrong shape for key-lookup recognition. *)
let users_catalog_with kind table_name =
  if table_name = "users" then Some kind else None

let id_equals_int64_literal value =
  expression_compare
    ~left:(expression_attribute_reference "id")
    ~operator:Equal
    ~right:(expression_literal (Scalar.Int64 value))

let scan_users_restricted_by predicate : Logical.t =
  Restrict
    {
      input = Scan { table_name = "users"; written_as = "scan" };
      predicate;
      written_as = "restrict";
    }

let test_key_equality_literal_folds_to_key_lookup () =
  let logical = scan_users_restricted_by (id_equals_int64_literal 5L) in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Restrict(Scan, id = 5) -> Key_lookup(users, 5)"
    (Physical.Key_lookup { table_name = "users"; key = [ ("id", Int64 5L) ] })
    physical

let test_mirrored_key_equality_literal_folds () =
  (* Same recognition, but the literal is on the left of the [Equal]. *)
  let logical =
    scan_users_restricted_by
      (expression_compare
         ~left:(expression_literal (Scalar.Int64 5L))
         ~operator:Equal
         ~right:(expression_attribute_reference "id"))
  in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Restrict(Scan, 5 = id) -> Key_lookup(users, 5)"
    (Physical.Key_lookup { table_name = "users"; key = [ ("id", Int64 5L) ] })
    physical

let test_qualified_key_attribute_folds () =
  let logical =
    scan_users_restricted_by
      (expression_compare
         ~left:
           (expression_qualified_attribute_reference ~qualifier:"users"
              ~name:"id")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Int64 5L)))
  in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Restrict(Scan, users.id = 5) -> Key_lookup(users, 5)"
    (Physical.Key_lookup { table_name = "users"; key = [ ("id", Int64 5L) ] })
    physical

let test_mis_qualified_key_attribute_does_not_fold () =
  (* [orders.id = 5] over a [Scan "users"] mentions the right attribute name
     but a wrong qualifier -- the attribute reference doesn't resolve to the
     scanned table's key, so the predicate stays as a Filter. *)
  let predicate =
    expression_compare
      ~left:
        (expression_qualified_attribute_reference ~qualifier:"orders" ~name:"id")
      ~operator:Equal
      ~right:(expression_literal (Scalar.Int64 5L))
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Full_scan)"
    (Physical.Filter
       { input = Physical.Full_scan { table_name = "users" }; predicate })
    physical

let test_non_key_attribute_equality_does_not_fold () =
  let predicate =
    expression_compare
      ~left:(expression_attribute_reference "name")
      ~operator:Equal
      ~right:(expression_literal (Scalar.String "Alice"))
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Full_scan)"
    (Physical.Filter
       { input = Physical.Full_scan { table_name = "users" }; predicate })
    physical

let test_key_inequality_does_not_fold () =
  let predicate =
    expression_compare
      ~left:(expression_attribute_reference "id")
      ~operator:Not_equal
      ~right:(expression_literal (Scalar.Int64 5L))
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Full_scan)"
    (Physical.Filter
       { input = Physical.Full_scan { table_name = "users" }; predicate })
    physical

let test_key_equality_with_residual_conjunct_folds () =
  (* [id = 5 and active] partitions: [id = 5] folds into the lookup,
     [active] stays as the Filter's predicate. *)
  let predicate =
    expression_and
      ~left:(id_equals_int64_literal 5L)
      ~right:(expression_attribute_reference "active")
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Filter(active, Key_lookup(users, 5))"
    (Physical.Filter
       {
         input =
           Physical.Key_lookup
             { table_name = "users"; key = [ ("id", Int64 5L) ] };
         predicate = expression_attribute_reference "active";
       })
    physical

let test_residual_then_key_equality_folds () =
  (* Same as above but with the key conjunct on the right side of the [And].
     The partitioning has to find it regardless of position. *)
  let predicate =
    expression_and
      ~left:(expression_attribute_reference "active")
      ~right:(id_equals_int64_literal 5L)
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Filter(active, Key_lookup(users, 5))"
    (Physical.Filter
       {
         input =
           Physical.Key_lookup
             { table_name = "users"; key = [ ("id", Int64 5L) ] };
         predicate = expression_attribute_reference "active";
       })
    physical

let test_two_key_equalities_keep_first_and_drop_rest_into_residual () =
  (* [id = 5 and id = 7] is a contradiction at runtime; we don't try to
     constant-fold. The first key-equality folds; the second stays in the
     residual Filter and evaluates to false against the fetched row. *)
  let predicate =
    expression_and
      ~left:(id_equals_int64_literal 5L)
      ~right:(id_equals_int64_literal 7L)
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Filter(id = 7, Key_lookup(users, 5))"
    (Physical.Filter
       {
         input =
           Physical.Key_lookup
             { table_name = "users"; key = [ ("id", Int64 5L) ] };
         predicate = id_equals_int64_literal 7L;
       })
    physical

let test_three_way_conjunction_rebuilds_two_conjunct_residual () =
  (* [id = 5 and name = "Alice" and active] parses left-associative as
     [(id = 5 and name = "Alice") and active]. Flattening yields three
     conjuncts; [id = 5] folds; the residual rebuilds as
     [name = "Alice" and active] (left-associative). *)
  let name_equals_alice =
    expression_compare
      ~left:(expression_attribute_reference "name")
      ~operator:Equal
      ~right:(expression_literal (Scalar.String "Alice"))
  in
  let predicate =
    expression_and
      ~left:
        (expression_and
           ~left:(id_equals_int64_literal 5L)
           ~right:name_equals_alice)
      ~right:(expression_attribute_reference "active")
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  let expected_residual =
    expression_and ~left:name_equals_alice
      ~right:(expression_attribute_reference "active")
  in
  Alcotest.(check physical_testable)
    "Filter(name = \"Alice\" and active, Key_lookup(users, 5))"
    (Physical.Filter
       {
         input =
           Physical.Key_lookup
             { table_name = "users"; key = [ ("id", Int64 5L) ] };
         predicate = expected_residual;
       })
    physical

let test_right_associative_nesting_flattens () =
  (* Same three-conjunct predicate but parenthesised the other way:
     [active and (id = 5 and name = "Alice")]. Flattening must walk both
     sides of the [And] tree so the key conjunct in the middle is still
     found. *)
  let name_equals_alice =
    expression_compare
      ~left:(expression_attribute_reference "name")
      ~operator:Equal
      ~right:(expression_literal (Scalar.String "Alice"))
  in
  let predicate =
    expression_and
      ~left:(expression_attribute_reference "active")
      ~right:
        (expression_and
           ~left:(id_equals_int64_literal 5L)
           ~right:name_equals_alice)
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  let expected_residual =
    expression_and
      ~left:(expression_attribute_reference "active")
      ~right:name_equals_alice
  in
  Alcotest.(check physical_testable)
    "Filter(active and name = \"Alice\", Key_lookup(users, 5))"
    (Physical.Filter
       {
         input =
           Physical.Key_lookup
             { table_name = "users"; key = [ ("id", Int64 5L) ] };
         predicate = expected_residual;
       })
    physical

let test_conjunction_with_no_key_equality_does_not_fold () =
  (* No conjunct names the key; the rewrite must not invent one and must
     keep the original predicate intact for [Filter (Full_scan ...)]. *)
  let name_equals_alice =
    expression_compare
      ~left:(expression_attribute_reference "name")
      ~operator:Equal
      ~right:(expression_literal (Scalar.String "Alice"))
  in
  let predicate =
    expression_and ~left:name_equals_alice
      ~right:(expression_attribute_reference "active")
  in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Full_scan)"
    (Physical.Filter
       { input = Physical.Full_scan { table_name = "users" }; predicate })
    physical

let test_unknown_table_skips_folding () =
  (* If the catalog can't tell us what the key is, fold nothing. The eval
     layer will produce its existing "unknown table" failure later. *)
  let predicate = id_equals_int64_literal 5L in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Full_scan) when catalog returns None"
    (Physical.Filter
       { input = Physical.Full_scan { table_name = "users" }; predicate })
    physical

(* A [users] kind whose key is [tenant] and then [id], the reverse of the order
   the table has them in. *)
let users_by_tenant_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "users" };
        { name = "tenant"; kind = Int64; qualifier = Some "users" };
      ];
    refinements =
      [
        Key
          [
            { qualifier = Some "users"; name = "tenant" };
            { qualifier = Some "users"; name = "id" };
          ];
      ];
  }

let test_several_key_attributes_fold_in_key_order () =
  let tenant_equals_two =
    expression_compare
      ~left:(expression_attribute_reference "tenant")
      ~operator:Equal
      ~right:(expression_literal (Scalar.Int64 2L))
  in
  let predicate =
    expression_and ~left:(id_equals_int64_literal 5L) ~right:tenant_equals_two
  in
  let physical =
    Translate.translate
      ~find_table_kind:(users_catalog_with users_by_tenant_kind)
      ~find_row_count:find_equal_row_count
      (scan_users_restricted_by predicate)
  in
  Alcotest.(check physical_testable)
    "tenant, then id"
    (Physical.Key_lookup
       {
         table_name = "users";
         key = [ ("tenant", Int64 2L); ("id", Int64 5L) ];
       })
    physical

let test_part_of_a_key_does_not_fold () =
  let predicate = id_equals_int64_literal 5L in
  let physical =
    Translate.translate
      ~find_table_kind:(users_catalog_with users_by_tenant_kind)
      ~find_row_count:find_equal_row_count
      (scan_users_restricted_by predicate)
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Full_scan)"
    (Physical.Filter
       { input = Physical.Full_scan { table_name = "users" }; predicate })
    physical

let test_string_key_folds () =
  let kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = String; qualifier = Some "users" } ];
      refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
    }
  in
  let key : Scalar.value = String "alice" in
  let predicate =
    expression_compare
      ~left:(expression_attribute_reference "id")
      ~operator:Equal ~right:(expression_literal key)
  in
  let physical =
    Translate.translate ~find_table_kind:(users_catalog_with kind)
      ~find_row_count:find_equal_row_count
      (scan_users_restricted_by predicate)
  in
  Alcotest.(check physical_testable)
    "a lookup by the string"
    (Physical.Key_lookup { table_name = "users"; key = [ ("id", key) ] })
    physical

let test_missing_key_does_not_fold () =
  let kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Int64; qualifier = Some "users" } ];
      refinements = [];
    }
  in
  let predicate = id_equals_int64_literal 5L in
  let logical = scan_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:(users_catalog_with kind)
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Full_scan) for tables with no key"
    (Physical.Filter
       { input = Physical.Full_scan { table_name = "users" }; predicate })
    physical

let renamed_users_restricted_by predicate : Logical.t =
  Restrict
    {
      input =
        Requalify
          {
            input = Scan { table_name = "users"; written_as = "scan" };
            qualifier = "u";
          };
      predicate;
      written_as = "restrict";
    }

let qualified_id_equals_five qualifier =
  expression_compare
    ~left:(expression_qualified_attribute_reference ~qualifier ~name:"id")
    ~operator:Equal
    ~right:(expression_literal (Scalar.Int64 5L))

let renamed_lookup : Physical.t =
  Requalify
    {
      input = Key_lookup { table_name = "users"; key = [ ("id", Int64 5L) ] };
      qualifier = "u";
    }

let test_renamed_table's_key_folds () =
  let logical = renamed_users_restricted_by (qualified_id_equals_five "u") in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "the lookup goes below the rename" renamed_lookup physical

let test_renamed_table's_bare_key_folds () =
  let logical = renamed_users_restricted_by (id_equals_int64_literal 5L) in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "a bare id is the renamed table's key" renamed_lookup physical

(* The other conjuncts use the new name, so they can't go below the rename. *)
let test_renamed_table's_other_conjuncts_stay_above_the_rename () =
  let u_active =
    expression_qualified_attribute_reference ~qualifier:"u" ~name:"active"
  in
  let logical =
    renamed_users_restricted_by
      (expression_and ~left:u_active ~right:(qualified_id_equals_five "u"))
  in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Filter(u.active, Requalify(u, Key_lookup(users, 5)))"
    (Filter { input = renamed_lookup; predicate = u_active })
    physical

(* Inside a subquery, [users.id] can belong to an enclosing row. It isn't the
   renamed table's key. *)
let test_renamed_table's_old_name_does_not_fold () =
  let predicate = qualified_id_equals_five "users" in
  let logical = renamed_users_restricted_by predicate in
  let physical =
    Translate.translate ~find_table_kind:users_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "stays as Filter(Requalify(Full_scan))"
    (Filter
       {
         input =
           Requalify
             { input = Full_scan { table_name = "users" }; qualifier = "u" };
         predicate;
       })
    physical

let test_key_lookup_pipeline_yields_one_row () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let logical = scan_users_restricted_by (id_equals_int64_literal 1L) in
      let find_table_kind = find_stored_table_kind environment transaction in
      let physical =
        Translate.translate ~find_table_kind
          ~find_row_count:find_equal_row_count logical
      in
      Alcotest.(check physical_testable)
        "translates through the real catalog to Key_lookup"
        (Physical.Key_lookup
           { table_name = "users"; key = [ ("id", Int64 1L) ] })
        physical;
      Execution.Eval.eval_read environment transaction physical
        (expect_relation (fun relation ->
             let rows = List.of_seq relation.value in
             Alcotest.(check row_list_testable)
               "Alice's row from the lookup"
               [ List.nth expected_users_rows 0 ]
               rows)))

let () =
  Alcotest.run "translate_key_lookup"
    [
      ( "fold",
        [
          Alcotest.test_case "key = literal folds to Key_lookup" `Quick
            test_key_equality_literal_folds_to_key_lookup;
          Alcotest.test_case "literal = key (mirrored) folds to Key_lookup"
            `Quick test_mirrored_key_equality_literal_folds;
          Alcotest.test_case "qualified key attribute folds to Key_lookup"
            `Quick test_qualified_key_attribute_folds;
        ] );
      ( "no fold",
        [
          Alcotest.test_case
            "key attribute with the wrong table qualifier does not fold" `Quick
            test_mis_qualified_key_attribute_does_not_fold;
          Alcotest.test_case "equality on a non-key attribute does not fold"
            `Quick test_non_key_attribute_equality_does_not_fold;
          Alcotest.test_case "inequality on the key attribute does not fold"
            `Quick test_key_inequality_does_not_fold;
          Alcotest.test_case "conjunction with no key equality does not fold"
            `Quick test_conjunction_with_no_key_equality_does_not_fold;
        ] );
      ( "conjunct partitioning",
        [
          Alcotest.test_case
            "key = literal and <other> folds with the other as a residual \
             Filter"
            `Quick test_key_equality_with_residual_conjunct_folds;
          Alcotest.test_case
            "<other> and key = literal also folds (position-independent)" `Quick
            test_residual_then_key_equality_folds;
          Alcotest.test_case
            "two key equalities keep the first and drop the rest into the \
             residual"
            `Quick
            test_two_key_equalities_keep_first_and_drop_rest_into_residual;
          Alcotest.test_case
            "three-way conjunction with one key equality rebuilds a \
             two-conjunct residual"
            `Quick test_three_way_conjunction_rebuilds_two_conjunct_residual;
          Alcotest.test_case
            "right-associative nesting flattens for partitioning" `Quick
            test_right_associative_nesting_flattens;
        ] );
      ( "catalog preconditions",
        [
          Alcotest.test_case
            "catalog without the table skips folding (falls through to \
             Full_scan)"
            `Quick test_unknown_table_skips_folding;
          Alcotest.test_case "several key attributes fold in key order" `Quick
            test_several_key_attributes_fold_in_key_order;
          Alcotest.test_case "part of a key does not fold" `Quick
            test_part_of_a_key_does_not_fold;
          Alcotest.test_case "string key folds" `Quick test_string_key_folds;
          Alcotest.test_case "table with no key does not fold" `Quick
            test_missing_key_does_not_fold;
        ] );
      ( "renamed table",
        [
          Alcotest.test_case "a renamed table's key folds" `Quick
            test_renamed_table's_key_folds;
          Alcotest.test_case "a renamed table's bare key folds" `Quick
            test_renamed_table's_bare_key_folds;
          Alcotest.test_case
            "a renamed table's other conjuncts stay above the rename" `Quick
            test_renamed_table's_other_conjuncts_stay_above_the_rename;
          Alcotest.test_case "a renamed table's old name does not fold" `Quick
            test_renamed_table's_old_name_does_not_fold;
        ] );
      ( "pipeline",
        [
          Alcotest.test_case
            "end-to-end: pipeline translates and evaluates against the fixture"
            `Quick test_key_lookup_pipeline_yields_one_row;
        ] );
    ]
