open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

(* CPS-shaped executor. Every operator is in continuation-passing form so
   the consumer's [continue] runs inside whatever cursor and resource
   scopes the plan opens, letting rows stream directly from live
   cursors rather than being eagerly materialised.

   The annotation makes [eval_in] polymorphic in the continuation's result
   inside its own body: a subquery runs with a continuation of its own,
   whose result differs from the enclosing plan's.

   [write_transaction] is [Some transaction] when the caller came through
   [eval_write], and is the same transaction as [context]'s, typed as one
   that can write. It stays out of [context] so that only the write
   operators get it. *)
let rec eval_in :
    'perm 'a.
    write_transaction:[ `Read | `Write ] Storage.Engine.transaction option ->
    ('perm, 'a) Sub_plan_evaluator.eval =
 fun ~write_transaction context plan continue ->
  let eval_relation = eval_relation_in ~write_transaction in
  let eval_subquery : Sub_plan_evaluator.eval_subquery =
    {
      eval_subquery =
        (fun ~enclosing subquery continue ->
          eval_relation_in ~write_transaction { context with enclosing }
            subquery continue);
    }
  in
  (* [context], but able to write. *)
  let require_write_context () =
    match write_transaction with
    | Some write_transaction -> { context with transaction = write_transaction }
    (* [Logical.required_access] reports [`Write] for every plan holding a
       write operator, and the caller routes such plans to [eval_write]. *)
    | None -> assert false
  in
  (* [~eval:(eval_in ~write_transaction)] is written out at each use rather
     than bound once: a let-bound partial application isn't polymorphic, and
     the uses need contexts with different permissions. *)
  match (plan : Plan.Physical.t) with
  | Create_table { table_name; source; generated_attribute } ->
      Eval_create_table.evaluate
        ~eval:(eval_in ~write_transaction)
        (require_write_context ()) ~table_name ~source ~generated_attribute
        continue
  | Cross_product { left; right } ->
      Eval_nested_loop_join.evaluate ~eval_relation ~eval_subquery context ~left
        ~right ~predicate:None continue
  | Create_index { table_name; attribute_name } ->
      Eval_create_index.evaluate (require_write_context ()) ~table_name
        ~attribute_name continue
  | Drop_table { table_name } ->
      Eval_drop_table.evaluate (require_write_context ()) ~table_name continue
  | Expression expression ->
      continue
        (Term.Scalar_value (Eval_expression.evaluate ~eval_subquery expression))
  | Filter { input; predicate } ->
      Eval_filter.evaluate ~eval_relation ~eval_subquery context ~input
        ~predicate continue
  | Full_scan { table_name } ->
      Eval_full_scan.evaluate context ~table_name continue
  | Hash_join
      { left; right; left_join_reference; right_join_reference; build_side } ->
      Eval_hash_join.evaluate ~eval_relation context ~left ~right
        ~left_join_reference ~right_join_reference ~build_side continue
  | Key_lookup_join
      {
        outer;
        inner_table_name;
        inner_qualifier;
        inner_predicate;
        key;
        inner_position;
      } ->
      Eval_key_lookup_join.evaluate ~eval_relation ~eval_subquery context ~outer
        ~inner_table_name ~inner_qualifier ~inner_predicate ~key ~inner_position
        continue
  | Key_range_scan { table_name; range } ->
      Eval_key_range_scan.evaluate context ~table_name ~range continue
  | Key_lookup { table_name; key } ->
      Eval_key_lookup.evaluate context ~table_name
        ~key_values:(List.map snd key) continue
  | Index_scan { table_name; attribute_name; value } ->
      Eval_index_scan.evaluate context ~table_name ~attribute_name ~value
        continue
  | Insert { table_name; source } ->
      Eval_insert.evaluate
        ~eval:(eval_in ~write_transaction)
        (require_write_context ()) ~table_name ~source continue
  | Nested_loop_join { left; right; predicate } ->
      Eval_nested_loop_join.evaluate ~eval_relation ~eval_subquery context ~left
        ~right ~predicate:(Some predicate) continue
  | Project { input; items } ->
      Eval_project.evaluate ~eval_relation context ~input ~items continue
  | Relation_literal { kind; rows } ->
      Eval_relation_literal.evaluate ~kind ~rows continue
  | Relation_type_literal kind -> continue (Term.Relation_kind kind)
  | Row_literal { attribute_values } ->
      Eval_row_literal.evaluate attribute_values continue
  | Row_type_literal row_kind -> continue (Term.Row_kind row_kind)
  | Tables -> Eval_tables.evaluate context continue
  | Type_of { input } -> Eval_type_of.evaluate context ~input continue
  | Requalify { input; qualifier } ->
      Eval_requalify.evaluate
        ~eval:(eval_in ~write_transaction)
        context ~input ~qualifier continue

(* CPS helper for internal recursion: a relational operator's sub-plan always
   produces a [Term.Relation_value]. *)
and eval_relation_in :
    'perm 'a.
    write_transaction:[ `Read | `Write ] Storage.Engine.transaction option ->
    ('perm, 'a) Sub_plan_evaluator.eval_relation =
 fun ~write_transaction context plan continue ->
  eval_in ~write_transaction context plan (function
    | Term.Relation_value relation -> continue relation
    | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
    | Term.Row_value _ | Term.Row_kind _ ->
        (* Typecheck rejects any input to a relational operator that isn't a
           relation. *)
        assert false)

let eval_read ?(work_counts = Work_counts.create ()) environment transaction
    plan continue =
  eval_in ~write_transaction:None
    { environment; transaction; enclosing = []; work_counts }
    plan continue

let eval_write ?(work_counts = Work_counts.create ()) environment transaction
    plan continue =
  eval_in ~write_transaction:(Some transaction)
    { environment; transaction; enclosing = []; work_counts }
    plan continue
