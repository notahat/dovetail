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
    ('perm, 'a) Eval_recurse.eval =
 fun ~write_transaction context plan continue ->
  let eval = eval_in ~write_transaction in
  let eval_relation = eval_relation_in ~write_transaction in
  (* A write operator recurses with a context that can write, so it gets its
     own recursor instance at that context's type. *)
  let eval_writing = eval_in ~write_transaction in
  let eval_subquery : Eval_recurse.eval_subquery =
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
  match (plan : Plan.Physical.t) with
  | Create_table { table_name; source } ->
      Eval_create_table.evaluate ~eval:eval_writing (require_write_context ())
        ~table_name ~source continue
  | CrossProduct { left; right } ->
      Eval_cross_product.evaluate ~eval_relation context ~left ~right continue
  | Drop_table { table_name } ->
      Eval_drop_table.evaluate (require_write_context ()) ~table_name continue
  | Expression expression ->
      continue
        (Term.Scalar_value (Eval_expression.evaluate ~eval_subquery expression))
  | Filter { input; predicate } ->
      Eval_filter.evaluate ~eval_relation ~eval_subquery context ~input
        ~predicate continue
  | FullScan { table } -> Eval_full_scan.evaluate context table continue
  | HashJoin { left; right; left_key_column; right_key_column } ->
      (* A nested loop on the key equality gives the same rows, in the same
         order, while considering every pair. *)
      let predicate : Plan.Physical.expression =
        Compare
          {
            left = Column left_key_column;
            operator = Equal;
            right = Column right_key_column;
          }
      in
      Eval_nested_loop_join.evaluate ~eval_relation ~eval_subquery context ~left
        ~right ~predicate continue
  | IndexedNestedLoopJoin
      {
        outer;
        inner_table;
        inner_qualifier;
        inner_predicate;
        outer_key_column;
        inner_position;
      } ->
      Eval_indexed_nested_loop_join.evaluate ~eval_relation ~eval_subquery
        context ~outer ~inner_table ~inner_qualifier ~inner_predicate
        ~outer_key_column ~inner_position continue
  | IndexLookup { table; key } ->
      Eval_index_lookup.evaluate context ~table ~key continue
  | Insert { table; source } ->
      Eval_insert.evaluate ~eval:eval_writing (require_write_context ())
        ~target_table:table ~source continue
  | NestedLoopJoin { left; right; predicate } ->
      Eval_nested_loop_join.evaluate ~eval_relation ~eval_subquery context ~left
        ~right ~predicate continue
  | Project { input; columns } ->
      Eval_project.evaluate ~eval_relation context ~input ~columns continue
  | Relation_literal { kind; rows } ->
      Eval_relation_literal.evaluate ~kind ~rows continue
  | Relation_type_literal kind -> continue (Term.Relation_kind kind)
  | Row_literal { fields } -> Eval_row_literal.evaluate fields continue
  | Row_type_literal row_kind -> continue (Term.Row_kind row_kind)
  | Tables -> Eval_tables.evaluate context continue
  | Type_op { input } -> Eval_type_op.evaluate context ~input continue
  | Requalify { input; qualifier } ->
      Eval_requalify.evaluate ~eval context ~input ~qualifier continue

(* CPS helper for internal recursion: a relational operator's sub-plan always
   produces a [Term.Relation_value]. The [Term.Relation_kind] arm only arises
   from the [Type_op] operator, which sits at the pipeline root and is never
   the input of another relational operator. *)
and eval_relation_in :
    'perm 'a.
    write_transaction:[ `Read | `Write ] Storage.Engine.transaction option ->
    ('perm, 'a) Eval_recurse.eval_relation =
 fun ~write_transaction context plan continue ->
  eval_in ~write_transaction context plan (function
    | Term.Relation_value relation -> continue relation
    | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
    | Term.Row_value _ | Term.Row_kind _ ->
        (* By construction relational sub-plans only ever produce relation
           values. Kinds arise from [Type_op]; the scalar and row arms have
           no constructors that wire into a relational sub-plan today. *)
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
