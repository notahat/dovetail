(** Tests for [Translate]'s [Key_lookup_join] rewrite.

    The rewrite widens the existing
    [Restrict (Cross_product (left, right), predicate)] arm: when one side is a
    [Scan], possibly under a [Requalify] and then a [Restrict], whose catalog
    kind has a single-attribute key, and the predicate contains a cross-side
    equality naming that key attribute, translate emits a [Key_lookup_join]
    streaming the other side. The key can be named bare or qualified, and a
    renamed side's key has its new qualifier. The side's own [Restrict] becomes
    the inner predicate, unless it holds a subquery that runs once per row or
    can become a [Key_lookup], which rule the side out. The join's predicate is
    flattened into a conjunct list; a key-equality conjunct is folded into the
    key lookup join, and any remaining conjuncts become a wrapping [Filter].
    Every other shape (no matching key, any other side, no key-equality
    conjunct) falls through to {!Physical.Hash_join} when there's an equality
    between the sides, as [test_translate_hash_join] covers, and to
    {!Physical.Nested_loop_join} otherwise.

    Each test builds its own in-test catalog so the unit tests don't need a live
    LMDB environment; pipeline-level integration tests live in
    [test_pipeline.ml]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* A users kind with a single int64 key, identical to
   [Fixture.users_kind] but rebuilt in-test so unit tests don't need
   the LMDB fixture. *)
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

(* An orders kind with a single int64 key. Same shape as the
   fixture's, but locally defined for unit-test independence. *)
let orders_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "orders" };
        { name = "user_id"; kind = Int64; qualifier = Some "orders" };
        { name = "description"; kind = String; qualifier = Some "orders" };
        { name = "amount"; kind = Int64; qualifier = Some "orders" };
      ];
    refinements = [ Key [ { qualifier = Some "orders"; name = "id" } ] ];
  }

(* A second table whose key is also a single Int64 [id]. Used to
   build the "both sides qualify" tiebreaker case: [users.id = admins.id]
   has the key attribute referenced on both sides of the equality. *)
let admins_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "admins" };
        { name = "level"; kind = Int64; qualifier = Some "admins" };
      ];
    refinements = [ Key [ { qualifier = Some "admins"; name = "id" } ] ];
  }

(* A catalog that knows about [users] and [orders]. The canonical test
   case for the rewrite uses this. *)
let users_and_orders_catalog table_name =
  match table_name with
  | "users" -> Some users_kind
  | "orders" -> Some orders_kind
  | _ -> None

(* A catalog that knows about [users] and [admins] -- both with key [id]
   in the same kind. Drives the both-sides-qualify tiebreaker test. *)
let users_and_admins_catalog table_name =
  match table_name with
  | "users" -> Some users_kind
  | "admins" -> Some admins_kind
  | _ -> None

let users_id_attribute =
  qualified_row_attribute_reference ~qualifier:"users" ~name:"id"

let orders_user_id_attribute =
  qualified_row_attribute_reference ~qualifier:"orders" ~name:"user_id"

let admins_id_attribute =
  qualified_row_attribute_reference ~qualifier:"admins" ~name:"id"

let users_id_equals_orders_user_id =
  expression_compare ~left:(Attribute_reference users_id_attribute)
    ~operator:Equal ~right:(Attribute_reference orders_user_id_attribute)

let users_join_orders_on_key_equality : Logical.t =
  Restrict
    {
      input =
        Cross_product
          {
            left = Scan { table_name = "users"; written_as = "scan" };
            right = Scan { table_name = "orders"; written_as = "scan" };
            written_as = "cross";
          };
      predicate = users_id_equals_orders_user_id;
      written_as = "restrict";
    }

let test_canonical_users_id_equals_orders_user_id_folds () =
  (* [users | join orders on users.id = orders.user_id]: users.id is the
     key of [users], so users is the inner. Orders streams as outer; the
     outer's [orders.user_id] is the probe key. Users sat on the left of
     the Cross_product, so inner_position = Left -- output attributes are
     users.* then orders.* . *)
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count users_join_orders_on_key_equality
  in
  Alcotest.(check physical_testable)
    "Restrict(Cross_product, users.id = orders.user_id) -> Key_lookup_join \
     streaming orders, probing users"
    (key_lookup_join ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Left
       (Full_scan { table_name = "orders" }))
    physical

let test_mirrored_equality_folds_to_the_same_key_lookup_join () =
  (* [orders.user_id = users.id] is the same equality with sides
     swapped; the rewrite must recognise both orientations. *)
  let predicate =
    expression_compare ~left:(Attribute_reference orders_user_id_attribute)
      ~operator:Equal ~right:(Attribute_reference users_id_attribute)
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "mirrored key equality produces the same key lookup join"
    (key_lookup_join ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Left
       (Full_scan { table_name = "orders" }))
    physical

let test_syntactic_flip_picks_users_as_inner_with_right_position () =
  (* Cross_product now has orders on the left and users on the right.
     Users is still the only key-equality candidate, so users is still
     the inner -- but now its logical side is Right, so the output's
     attribute order is orders.* then users.* (outer-then-inner). *)
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "orders"; written_as = "scan" };
              right = Scan { table_name = "users"; written_as = "scan" };
              written_as = "cross";
            };
        predicate = users_id_equals_orders_user_id;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "users on the right -> inner_position = Right"
    (key_lookup_join ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Right
       (Full_scan { table_name = "orders" }))
    physical

let test_both_sides_qualify_tiebreaker_picks_right_as_inner () =
  (* [users.id = admins.id] over [Scan users x Scan admins]: both
     tables have an Int64 key named [id], and each side of the equality
     references one candidate's key. The plan's tiebreaker says prefer
     left as outer, right as inner -- so admins (right) becomes the
     inner with inner_position = Right. *)
  let predicate =
    expression_compare ~left:(Attribute_reference users_id_attribute)
      ~operator:Equal ~right:(Attribute_reference admins_id_attribute)
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "admins"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_admins_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "both qualify -> right (admins) is the inner"
    (key_lookup_join ~inner_table_name:"admins"
       ~key:[ ("id", users_id_attribute) ]
       ~inner_position:`Right
       (Full_scan { table_name = "users" }))
    physical

let test_inner_candidate_wrapped_in_project_falls_back () =
  (* The inner has to be a table the join can look rows up in, with at
     most a restrict over it. If a side is wrapped in [Project], the
     key-lookup-join rewrite doesn't apply, and the equality makes a hash join. *)
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left =
                Project
                  {
                    input = Scan { table_name = "users"; written_as = "scan" };
                    entries =
                      projection_entries [ row_attribute_reference "id" ];
                    written_as = "project";
                  };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate = users_id_equals_orders_user_id;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "users wrapped in Project -> Hash_join"
    (Physical.Hash_join
       {
         left =
           Physical.Project
             {
               input = Physical.Full_scan { table_name = "users" };
               items = Projection.of_references [ row_attribute_reference "id" ];
             };
         right = Physical.Full_scan { table_name = "orders" };
         left_join_reference = users_id_attribute;
         right_join_reference = orders_user_id_attribute;
         build_side = `Right;
       })
    physical

let test_equality_on_non_key_attributes_falls_back () =
  (* [users.name = orders.description]: neither attribute is a key, so the
     key-lookup-join rewrite doesn't apply. The equality makes a hash join. *)
  let users_name =
    qualified_row_attribute_reference ~qualifier:"users" ~name:"name"
  in
  let orders_description =
    qualified_row_attribute_reference ~qualifier:"orders" ~name:"description"
  in
  let predicate =
    expression_compare ~left:(Attribute_reference users_name) ~operator:Equal
      ~right:(Attribute_reference orders_description)
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "non-key equality -> Hash_join"
    (Physical.Hash_join
       {
         left = Physical.Full_scan { table_name = "users" };
         right = Physical.Full_scan { table_name = "orders" };
         left_join_reference = users_name;
         right_join_reference = orders_description;
         build_side = `Right;
       })
    physical

let test_ordering_predicate_falls_back () =
  (* [users.id < orders.user_id]: the attribute references would qualify,
     but the operator isn't Equal. Falls through. *)
  let predicate =
    expression_compare ~left:(Attribute_reference users_id_attribute)
      ~operator:Less ~right:(Attribute_reference orders_user_id_attribute)
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "non-Equal predicate -> Nested_loop_join fallback"
    (Physical.Nested_loop_join
       {
         left = Physical.Full_scan { table_name = "users" };
         right = Physical.Full_scan { table_name = "orders" };
         predicate;
       })
    physical

let test_multiple_key_equalities_prefer_the_right_side_as_the_inner () =
  (* Two key-equalities, each matching a *different* candidate:
     conjunct 0 (users.id = admins.level) matches the users candidate
     only; conjunct 1 (users.active = admins.id) matches the admins
     candidate only. The tables have the same number of rows, so both cost
     the same, and the right side is the inner. Conjunct 0 stays in the
     residual. *)
  let users_id_equals_admins_level =
    expression_compare ~left:(Attribute_reference users_id_attribute)
      ~operator:Equal
      ~right:
        (expression_qualified_attribute_reference ~qualifier:"admins"
           ~name:"level")
  in
  let users_active_equals_admins_id =
    expression_compare
      ~left:
        (expression_qualified_attribute_reference ~qualifier:"users"
           ~name:"active")
      ~operator:Equal ~right:(Attribute_reference admins_id_attribute)
  in
  let predicate =
    expression_and ~left:users_id_equals_admins_level
      ~right:users_active_equals_admins_id
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "admins"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_admins_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "admins is the inner; the other key-eq goes to the residual"
    (Physical.Filter
       {
         input =
           key_lookup_join ~inner_table_name:"admins"
             ~key:
               [
                 ( "id",
                   qualified_row_attribute_reference ~qualifier:"users"
                     ~name:"active" );
               ]
             ~inner_position:`Right
             (Full_scan { table_name = "users" });
         predicate = users_id_equals_admins_level;
       })
    physical

let test_nested_and_tree_flattens_before_partitioning () =
  (* [(users.id = orders.user_id and r1) and r2]: a left-nested [And]
     tree. The partitioning step flattens it into [key_eq; r1; r2] and
     folds the key-eq, leaving [r1 and r2] in the residual. The residual
     conjuncts rebuild left-associatively, mirroring the parser's
     and-chains. *)
  let r1 = expression_attribute_reference "active" in
  let r2 =
    expression_compare
      ~left:
        (expression_qualified_attribute_reference ~qualifier:"orders"
           ~name:"amount")
      ~operator:Greater
      ~right:(expression_literal (Scalar.Int64 5L))
  in
  let predicate =
    expression_and
      ~left:(expression_and ~left:users_id_equals_orders_user_id ~right:r1)
      ~right:r2
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "nested And tree flattens; residual rebuilt left-associatively"
    (Physical.Filter
       {
         input =
           key_lookup_join ~inner_table_name:"users"
             ~key:[ ("id", orders_user_id_attribute) ]
             ~inner_position:`Left
             (Full_scan { table_name = "orders" });
         predicate = expression_and ~left:r1 ~right:r2;
       })
    physical

let test_reversed_conjunct_order_folds_to_the_same_plan () =
  (* [orders.amount > 5 and users.id = orders.user_id]: same conjuncts
     as the canonical residual case, but with the key-eq conjunct in the
     trailing position. The partition walk finds the key-eq wherever it
     sits, so the resulting plan is identical to the leading-key-eq
     version (residual conjuncts otherwise preserve order). *)
  let residual = expression_attribute_reference "active" in
  let predicate =
    expression_and ~left:residual ~right:users_id_equals_orders_user_id
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "reversed conjunct order folds to the same Filter(residual, INLJ)"
    (Physical.Filter
       {
         input =
           key_lookup_join ~inner_table_name:"users"
             ~key:[ ("id", orders_user_id_attribute) ]
             ~inner_position:`Left
             (Full_scan { table_name = "orders" });
         predicate = residual;
       })
    physical

let test_key_equality_with_residual_conjunct_folds_and_wraps_in_filter () =
  (* [users.id = orders.user_id and active]: the key-equality conjunct
     folds into the Key_lookup_join; the [active] conjunct stays
     in a wrapping Filter. (The bare [active] reference is resolved
     against the join's combined row kind at eval time, the same way the
     pre-fold Nested_loop_join would have resolved it.) *)
  let residual = expression_attribute_reference "active" in
  let predicate =
    expression_and ~left:users_id_equals_orders_user_id ~right:residual
  in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "key-eq + residual -> Filter(residual, Key_lookup_join(...))"
    (Physical.Filter
       {
         input =
           key_lookup_join ~inner_table_name:"users"
             ~key:[ ("id", orders_user_id_attribute) ]
             ~inner_position:`Left
             (Full_scan { table_name = "orders" });
         predicate = residual;
       })
    physical

let test_on_clause_and_trailing_restrict_produce_the_same_plan () =
  (* Syntactic-equivalence invariant: a conjunct lives in the same
     physical plan whether the user spells it on the [on]-clause or in
     a trailing [| restrict]. Building both as logical plans:

       (a) Restrict(Cross_product, key_eq and amount_gt)
       (b) Restrict(Restrict(Cross_product, key_eq), amount_gt)

     ... and translating both should produce equal Physical.t values.
     Without partitioning (or with a pushdown rule that ran on (a)
     only), the two forms would diverge -- the user's stylistic choice
     would silently change performance. *)
  let amount_greater_than_five =
    expression_compare
      ~left:
        (expression_qualified_attribute_reference ~qualifier:"orders"
           ~name:"amount")
      ~operator:Greater
      ~right:(expression_literal (Scalar.Int64 5L))
  in
  let cross_product : Logical.t =
    Cross_product
      {
        left = Scan { table_name = "users"; written_as = "scan" };
        right = Scan { table_name = "orders"; written_as = "scan" };
        written_as = "cross";
      }
  in
  let on_clause_form : Logical.t =
    Restrict
      {
        input = cross_product;
        predicate =
          expression_and ~left:users_id_equals_orders_user_id
            ~right:amount_greater_than_five;
        written_as = "restrict";
      }
  in
  let trailing_restrict_form : Logical.t =
    Restrict
      {
        input =
          Restrict
            {
              input = cross_product;
              predicate = users_id_equals_orders_user_id;
              written_as = "restrict";
            };
        predicate = amount_greater_than_five;
        written_as = "restrict";
      }
  in
  let from_on_clause =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count on_clause_form
  in
  let from_trailing_restrict =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count trailing_restrict_form
  in
  Alcotest.(check physical_testable)
    "on-clause [and] and trailing [| restrict] yield the same plan"
    from_on_clause from_trailing_restrict

let test_conjunction_with_no_key_equality_falls_back () =
  (* [users.name = orders.description and orders.amount > 5]: every
     conjunct involves non-key attributes, so no candidate's key is named
     by any conjunct. The first conjunct makes a hash join, and the
     second filters its rows. *)
  let users_name =
    qualified_row_attribute_reference ~qualifier:"users" ~name:"name"
  in
  let orders_description =
    qualified_row_attribute_reference ~qualifier:"orders" ~name:"description"
  in
  let conjunct_a =
    expression_compare ~left:(Attribute_reference users_name) ~operator:Equal
      ~right:(Attribute_reference orders_description)
  in
  let conjunct_b =
    expression_compare
      ~left:
        (expression_qualified_attribute_reference ~qualifier:"orders"
           ~name:"amount")
      ~operator:Greater
      ~right:(expression_literal (Scalar.Int64 5L))
  in
  let predicate = expression_and ~left:conjunct_a ~right:conjunct_b in
  let logical : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = Scan { table_name = "users"; written_as = "scan" };
              right = Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "conjunction with no key-eq -> Filter over a Hash_join"
    (Physical.Filter
       {
         input =
           Hash_join
             {
               left = Physical.Full_scan { table_name = "users" };
               right = Physical.Full_scan { table_name = "orders" };
               left_join_reference = users_name;
               right_join_reference = orders_description;
               build_side = `Right;
             };
         predicate = conjunct_b;
       })
    physical

(* [Restrict (Cross_product (users, orders), predicate)]. *)
let users_cross_orders_where predicate : Logical.t =
  Restrict
    {
      input =
        Cross_product
          {
            left = Scan { table_name = "users"; written_as = "scan" };
            right = Scan { table_name = "orders"; written_as = "scan" };
            written_as = "cross";
          };
      predicate;
      written_as = "restrict";
    }

let orders_id_equals_orders_user_id =
  expression_compare
    ~left:
      (expression_qualified_attribute_reference ~qualifier:"orders" ~name:"id")
    ~operator:Equal ~right:(Attribute_reference orders_user_id_attribute)

let test_an_equality_within_the_inner_side_falls_back () =
  (* [orders.id = orders.user_id] names orders' key, but the other attribute is
     orders' too, so the outer side has nothing to probe with. *)
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (users_cross_orders_where orders_id_equals_orders_user_id)
  in
  Alcotest.(check physical_testable)
    "equality within orders -> Nested_loop_join fallback"
    (Physical.Nested_loop_join
       {
         left = Physical.Full_scan { table_name = "users" };
         right = Physical.Full_scan { table_name = "orders" };
         predicate = orders_id_equals_orders_user_id;
       })
    physical

let test_an_equality_with_an_enclosing_row_falls_back () =
  (* Inside a subquery, [customers.order_id] can belong to an enclosing
     row, which neither side of the cross product holds. *)
  let predicate =
    expression_compare
      ~left:
        (expression_qualified_attribute_reference ~qualifier:"orders" ~name:"id")
      ~operator:Equal
      ~right:
        (expression_qualified_attribute_reference ~qualifier:"customers"
           ~name:"order_id")
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (users_cross_orders_where predicate)
  in
  Alcotest.(check physical_testable)
    "equality with an enclosing row -> Nested_loop_join fallback"
    (Physical.Nested_loop_join
       {
         left = Physical.Full_scan { table_name = "users" };
         right = Physical.Full_scan { table_name = "orders" };
         predicate;
       })
    physical

let test_a_later_conjunct_folds_past_an_equality_within_the_inner_side () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (users_cross_orders_where
         (expression_and ~left:orders_id_equals_orders_user_id
            ~right:users_id_equals_orders_user_id))
  in
  Alcotest.(check physical_testable)
    "first conjunct stays as the residual"
    (Physical.Filter
       {
         input =
           key_lookup_join ~inner_table_name:"users"
             ~key:[ ("id", orders_user_id_attribute) ]
             ~inner_position:`Left
             (Full_scan { table_name = "orders" });
         predicate = orders_id_equals_orders_user_id;
       })
    physical

let restrict predicate input : Logical.t =
  Restrict { input; predicate; written_as = "restrict" }

(* [Restrict (Cross_product (left, right), condition)], as [join] lowers to. *)
let join_on condition left right : Logical.t =
  restrict condition (Cross_product { left; right; written_as = "cross" })

let users : Logical.t = Scan { table_name = "users"; written_as = "scan" }
let orders : Logical.t = Scan { table_name = "orders"; written_as = "scan" }
let admins : Logical.t = Scan { table_name = "admins"; written_as = "scan" }
let active = expression_attribute_reference "active"

let amount_over_five =
  expression_compare
    ~left:(expression_attribute_reference "amount")
    ~operator:Greater
    ~right:(expression_literal (Scalar.Int64 5L))

let level_over_three =
  expression_compare
    ~left:(expression_attribute_reference "level")
    ~operator:Greater
    ~right:(expression_literal (Scalar.Int64 3L))

let id_equals_one =
  expression_compare
    ~left:(expression_attribute_reference "id")
    ~operator:Equal
    ~right:(expression_literal (Scalar.Int64 1L))

let users_id_equals_admins_id =
  expression_compare ~left:(Attribute_reference users_id_attribute)
    ~operator:Equal ~right:(Attribute_reference admins_id_attribute)

let test_a_filtered_table_can_be_the_inner () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id (restrict active users) orders)
  in
  Alcotest.(check physical_testable)
    "the restrict becomes the inner predicate"
    (key_lookup_join ~inner_predicate:active ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Left
       (Full_scan { table_name = "orders" }))
    physical

let test_both_sides_can_be_filtered () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id
         (restrict amount_over_five orders)
         (restrict active users))
  in
  Alcotest.(check physical_testable)
    "the outer's restrict stays a Filter"
    (key_lookup_join ~inner_predicate:active ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Right
       (Filter
          {
            input = Full_scan { table_name = "orders" };
            predicate = amount_over_five;
          }))
    physical

(* Making [admins] the inner would scan all of [users], instead of looking up
   only the users whose admins pass the restrict. *)
let test_an_unfiltered_inner_is_preferred () =
  let physical =
    Translate.translate ~find_table_kind:users_and_admins_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_admins_id users
         (restrict level_over_three admins))
  in
  Alcotest.(check physical_testable)
    "users is the inner, though admins is on the right"
    (key_lookup_join ~inner_table_name:"users"
       ~key:[ ("id", admins_id_attribute) ]
       ~inner_position:`Left
       (Filter
          {
            input = Full_scan { table_name = "admins" };
            predicate = level_over_three;
          }))
    physical

let test_an_unfiltered_inner_is_preferred_in_a_later_conjunct () =
  let users_name_equals_admins_id =
    expression_compare
      ~left:
        (expression_qualified_attribute_reference ~qualifier:"users"
           ~name:"name")
      ~operator:Equal ~right:(Attribute_reference admins_id_attribute)
  in
  let admins_level_attribute =
    qualified_row_attribute_reference ~qualifier:"admins" ~name:"level"
  in
  let users_id_equals_admins_level =
    expression_compare ~left:(Attribute_reference users_id_attribute)
      ~operator:Equal ~right:(Attribute_reference admins_level_attribute)
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_admins_catalog
      ~find_row_count:find_equal_row_count
      (join_on
         (expression_and ~left:users_name_equals_admins_id
            ~right:users_id_equals_admins_level)
         users
         (restrict level_over_three admins))
  in
  Alcotest.(check physical_testable)
    "users is the inner, though the first conjunct names admins' key"
    (Filter
       {
         input =
           key_lookup_join ~inner_table_name:"users"
             ~key:[ ("id", admins_level_attribute) ]
             ~inner_position:`Left
             (Filter
                {
                  input = Full_scan { table_name = "admins" };
                  predicate = level_over_three;
                });
         predicate = users_name_equals_admins_id;
       })
    physical

let test_a_side_that_becomes_a_key_lookup_is_not_the_inner () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id
         (restrict id_equals_one users)
         orders)
  in
  Alcotest.(check physical_testable)
    "users is still looked up once"
    (Physical.Hash_join
       {
         left = Key_lookup { table_name = "users"; key = [ ("id", Int64 1L) ] };
         right = Full_scan { table_name = "orders" };
         left_join_reference = users_id_attribute;
         right_join_reference = orders_user_id_attribute;
         build_side = `Left;
       })
    physical

let test_a_side_that_becomes_a_filtered_key_lookup_is_not_the_inner () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id
         (restrict (expression_and ~left:id_equals_one ~right:active) users)
         orders)
  in
  Alcotest.(check physical_testable)
    "users is still looked up once, then filtered"
    (Physical.Hash_join
       {
         left =
           Filter
             {
               input =
                 Key_lookup { table_name = "users"; key = [ ("id", Int64 1L) ] };
               predicate = active;
             };
         right = Full_scan { table_name = "orders" };
         left_join_reference = users_id_attribute;
         right_join_reference = orders_user_id_attribute;
         build_side = `Left;
       })
    physical

let test_a_side_filtered_by_a_subquery_that_runs_once_can_be_the_inner () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id
         (restrict (Exists orders) users)
         orders)
  in
  Alcotest.(check physical_testable)
    "the subquery becomes part of the inner predicate"
    (key_lookup_join
       ~inner_predicate:
         (Exists { plan = Full_scan { table_name = "orders" }; runs = Once })
       ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Left
       (Full_scan { table_name = "orders" }))
    physical

let orders_user_id_equals_users_id =
  expression_compare ~left:(Attribute_reference orders_user_id_attribute)
    ~operator:Equal ~right:(Attribute_reference users_id_attribute)

(* [exists(orders | restrict orders.user_id = users.id)], which uses the users
   row, so it runs once per row of users. As an inner predicate it would run
   once per probe instead, which can be far more often. *)
let users_have_an_order : Logical.t Expression.t =
  Exists (restrict orders_user_id_equals_users_id orders)

let users_have_an_order_translated : Physical.expression =
  Exists
    {
      plan =
        Filter
          {
            input = Full_scan { table_name = "orders" };
            predicate = orders_user_id_equals_users_id;
          };
      runs = Once_per_row;
    }

(* The plan for a join of users, filtered by [predicate], with orders, where
   users stays a filtered side of a hash join. *)
let hash_join_with_filtered_users predicate : Physical.t =
  Hash_join
    {
      left = Filter { input = Full_scan { table_name = "users" }; predicate };
      right = Full_scan { table_name = "orders" };
      left_join_reference = users_id_attribute;
      right_join_reference = orders_user_id_attribute;
      build_side = `Left;
    }

let test_a_side_filtered_by_a_subquery_that_runs_per_row_is_not_the_inner () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id
         (restrict users_have_an_order users)
         orders)
  in
  Alcotest.(check physical_testable)
    "the subquery stays in a Filter on users"
    (hash_join_with_filtered_users users_have_an_order_translated)
    physical

let test_a_side_filtered_by_subqueries_that_run_once_and_per_row_is_not_the_inner
    () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id
         (restrict
            (expression_and ~left:(Exists orders) ~right:users_have_an_order)
            users)
         orders)
  in
  Alcotest.(check physical_testable)
    "both subqueries stay in a Filter on users"
    (hash_join_with_filtered_users
       (expression_and
          ~left:
            (Exists
               {
                 Physical.plan = Full_scan { table_name = "orders" };
                 runs = Once;
               })
          ~right:users_have_an_order_translated))
    physical

let rename qualifier input : Logical.t = Requalify { input; qualifier }
let u_id_attribute = qualified_row_attribute_reference ~qualifier:"u" ~name:"id"

let u_id_equals_orders_user_id =
  expression_compare ~left:(Attribute_reference u_id_attribute) ~operator:Equal
    ~right:(Attribute_reference orders_user_id_attribute)

let test_a_renamed_table_can_be_the_inner () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on u_id_equals_orders_user_id (rename "u" users) orders)
  in
  Alcotest.(check physical_testable)
    "the new name becomes the inner qualifier"
    (key_lookup_join ~inner_qualifier:"u" ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Left
       (Full_scan { table_name = "orders" }))
    physical

let test_a_renamed_and_filtered_table_can_be_the_inner () =
  let u_active =
    expression_qualified_attribute_reference ~qualifier:"u" ~name:"active"
  in
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on u_id_equals_orders_user_id
         (restrict u_active (rename "u" users))
         orders)
  in
  Alcotest.(check physical_testable)
    "the join has both a qualifier and a predicate"
    (key_lookup_join ~inner_qualifier:"u" ~inner_predicate:u_active
       ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id_attribute) ]
       ~inner_position:`Left
       (Full_scan { table_name = "orders" }))
    physical

(* Both sides are [users], so only the qualifiers tell them apart. *)
let test_a_self_join_uses_the_renamed_side () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on
         (expression_compare ~left:(Attribute_reference users_id_attribute)
            ~operator:Equal ~right:(Attribute_reference u_id_attribute))
         users (rename "u" users))
  in
  Alcotest.(check physical_testable)
    "users streams, and u is looked up"
    (key_lookup_join ~inner_qualifier:"u" ~inner_table_name:"users"
       ~key:[ ("id", users_id_attribute) ]
       ~inner_position:`Right
       (Full_scan { table_name = "users" }))
    physical

(* Inside a subquery, [users.id] can belong to an enclosing row. It isn't the
   renamed table's key. *)
let test_a_renamed_table's_old_name_is_not_its_key () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on users_id_equals_orders_user_id (rename "u" users) orders)
  in
  Alcotest.(check physical_testable)
    "the condition stays in a Nested_loop_join"
    (Physical.Nested_loop_join
       {
         left =
           Requalify
             { input = Full_scan { table_name = "users" }; qualifier = "u" };
         right = Full_scan { table_name = "orders" };
         predicate = users_id_equals_orders_user_id;
       })
    physical

let test_a_renamed_side_that_becomes_a_key_lookup_is_not_the_inner () =
  let physical =
    Translate.translate ~find_table_kind:users_and_orders_catalog
      ~find_row_count:find_equal_row_count
      (join_on u_id_equals_orders_user_id
         (restrict id_equals_one (rename "u" users))
         orders)
  in
  Alcotest.(check physical_testable)
    "users is looked up once, then renamed"
    (Physical.Hash_join
       {
         left =
           Requalify
             {
               input =
                 Key_lookup { table_name = "users"; key = [ ("id", Int64 1L) ] };
               qualifier = "u";
             };
         right = Full_scan { table_name = "orders" };
         left_join_reference = u_id_attribute;
         right_join_reference = orders_user_id_attribute;
         build_side = `Left;
       })
    physical

(* Two tables with no attribute name in common, so every bare name belongs to
   one side of a join between them. *)
let countries_and_cities_catalog table_name : Relation.kind option =
  match table_name with
  | "countries" ->
      Some
        {
          row_kind =
            [
              { name = "code"; kind = String; qualifier = Some "countries" };
              { name = "large"; kind = Bool; qualifier = Some "countries" };
            ];
          refinements =
            [ Key [ { qualifier = Some "countries"; name = "code" } ] ];
        }
  | "cities" ->
      Some
        {
          row_kind =
            [
              { name = "id"; kind = Int64; qualifier = Some "cities" };
              { name = "country"; kind = String; qualifier = Some "cities" };
            ];
          refinements = [ Key [ { qualifier = Some "cities"; name = "id" } ] ];
        }
  | _ -> None

let countries : Logical.t =
  Scan { table_name = "countries"; written_as = "scan" }

let cities : Logical.t = Scan { table_name = "cities"; written_as = "scan" }

let country_equals_code =
  expression_compare
    ~left:(expression_attribute_reference "country")
    ~operator:Equal
    ~right:(expression_attribute_reference "code")

(* Check that joining [left] and [right] on [country = code] looks rows of
   [countries] up for each row of [cities]. *)
let check_looks_countries_up ?inner_qualifier ?inner_predicate ~inner_position
    description left right =
  Alcotest.(check physical_testable)
    description
    (key_lookup_join ?inner_qualifier ?inner_predicate
       ~inner_table_name:"countries"
       ~key:[ ("code", row_attribute_reference "country") ]
       ~inner_position
       (Full_scan { table_name = "cities" }))
    (Translate.translate ~find_table_kind:countries_and_cities_catalog
       ~find_row_count:find_equal_row_count
       (join_on country_equals_code left right))

let test_a_bare_name_can_be_the_key_of_either_side () =
  check_looks_countries_up "on the right" ~inner_position:`Right cities
    countries;
  check_looks_countries_up "on the left" ~inner_position:`Left countries cities

let test_a_bare_name_can_be_the_key_of_a_renamed_table () =
  check_looks_countries_up "renamed" ~inner_qualifier:"c" ~inner_position:`Right
    cities (rename "c" countries)

let test_a_bare_name_can_be_the_key_of_a_filtered_table () =
  check_looks_countries_up "filtered"
    ~inner_predicate:(expression_attribute_reference "large")
    ~inner_position:`Right cities
    (restrict (expression_attribute_reference "large") countries)

let () =
  Alcotest.run "translate_key_lookup_join"
    [
      ( "bare key",
        [
          Alcotest.test_case "a bare name can be the key of either side" `Quick
            test_a_bare_name_can_be_the_key_of_either_side;
          Alcotest.test_case "a bare name can be the key of a renamed table"
            `Quick test_a_bare_name_can_be_the_key_of_a_renamed_table;
          Alcotest.test_case "a bare name can be the key of a filtered table"
            `Quick test_a_bare_name_can_be_the_key_of_a_filtered_table;
        ] );
      ( "renamed inner",
        [
          Alcotest.test_case
            "a renamed side that becomes a key lookup isn't the inner" `Quick
            test_a_renamed_side_that_becomes_a_key_lookup_is_not_the_inner;
          Alcotest.test_case "a renamed table can be the inner" `Quick
            test_a_renamed_table_can_be_the_inner;
          Alcotest.test_case "a renamed and filtered table can be the inner"
            `Quick test_a_renamed_and_filtered_table_can_be_the_inner;
          Alcotest.test_case "a self-join uses the renamed side" `Quick
            test_a_self_join_uses_the_renamed_side;
          Alcotest.test_case "a renamed table's old name isn't its key" `Quick
            test_a_renamed_table's_old_name_is_not_its_key;
        ] );
      ( "filtered inner",
        [
          Alcotest.test_case "a filtered table can be the inner" `Quick
            test_a_filtered_table_can_be_the_inner;
          Alcotest.test_case "both sides can be filtered" `Quick
            test_both_sides_can_be_filtered;
          Alcotest.test_case "an unfiltered inner is preferred" `Quick
            test_an_unfiltered_inner_is_preferred;
          Alcotest.test_case
            "an unfiltered inner is preferred in a later conjunct" `Quick
            test_an_unfiltered_inner_is_preferred_in_a_later_conjunct;
          Alcotest.test_case "a side that becomes a key lookup isn't the inner"
            `Quick test_a_side_that_becomes_a_key_lookup_is_not_the_inner;
          Alcotest.test_case
            "a side that becomes a filtered key lookup isn't the inner" `Quick
            test_a_side_that_becomes_a_filtered_key_lookup_is_not_the_inner;
          Alcotest.test_case
            "a side filtered by a subquery that runs once can be the inner"
            `Quick
            test_a_side_filtered_by_a_subquery_that_runs_once_can_be_the_inner;
          Alcotest.test_case
            "a side filtered by a subquery that runs per row isn't the inner"
            `Quick
            test_a_side_filtered_by_a_subquery_that_runs_per_row_is_not_the_inner;
          Alcotest.test_case
            "a side filtered by subqueries that run once and per row isn't the \
             inner"
            `Quick
            test_a_side_filtered_by_subqueries_that_run_once_and_per_row_is_not_the_inner;
        ] );
      ( "fold",
        [
          Alcotest.test_case
            "users.id = orders.user_id folds: users as inner, Left position"
            `Quick test_canonical_users_id_equals_orders_user_id_folds;
          Alcotest.test_case
            "mirrored equality (orders.user_id = users.id) folds to the same \
             plan"
            `Quick test_mirrored_equality_folds_to_the_same_key_lookup_join;
          Alcotest.test_case
            "syntactic flip (orders on left, users on right) yields \
             inner_position = Right"
            `Quick test_syntactic_flip_picks_users_as_inner_with_right_position;
          Alcotest.test_case
            "both sides qualify -> tiebreaker picks right as inner" `Quick
            test_both_sides_qualify_tiebreaker_picks_right_as_inner;
          Alcotest.test_case
            "key-eq + residual conjunct folds into Filter(residual, \
             Key_lookup_join)"
            `Quick
            test_key_equality_with_residual_conjunct_folds_and_wraps_in_filter;
          Alcotest.test_case
            "reversed conjunct order (residual first) folds to the same plan"
            `Quick test_reversed_conjunct_order_folds_to_the_same_plan;
          Alcotest.test_case "nested And tree flattens before partitioning"
            `Quick test_nested_and_tree_flattens_before_partitioning;
          Alcotest.test_case
            "multiple key-eqs across different candidates: the right side is \
             the inner"
            `Quick
            test_multiple_key_equalities_prefer_the_right_side_as_the_inner;
          Alcotest.test_case
            "on-clause [and] and trailing [| restrict] produce the same plan"
            `Quick test_on_clause_and_trailing_restrict_produce_the_same_plan;
          Alcotest.test_case
            "a later conjunct folds past an equality within the inner side"
            `Quick
            test_a_later_conjunct_folds_past_an_equality_within_the_inner_side;
        ] );
      ( "no fold",
        [
          Alcotest.test_case
            "non-bare-Scan side (Project wrapping a scan) falls back" `Quick
            test_inner_candidate_wrapped_in_project_falls_back;
          Alcotest.test_case "equality on non-key attributes falls back" `Quick
            test_equality_on_non_key_attributes_falls_back;
          Alcotest.test_case "ordering predicate (id < user_id) falls back"
            `Quick test_ordering_predicate_falls_back;
          Alcotest.test_case
            "conjunction with no key-equality conjunct falls back" `Quick
            test_conjunction_with_no_key_equality_falls_back;
          Alcotest.test_case "an equality within the inner side falls back"
            `Quick test_an_equality_within_the_inner_side_falls_back;
          Alcotest.test_case "an equality with an enclosing row falls back"
            `Quick test_an_equality_with_an_enclosing_row_falls_back;
        ] );
    ]
