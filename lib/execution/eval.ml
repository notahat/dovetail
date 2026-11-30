open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

(* CPS-shaped executor. Every operator is in continuation-passing form so
   the consumer's [continue] runs inside whatever cursor and resource
   scopes the plan opens, letting rows stream directly from live
   cursors rather than being eagerly materialised.

   [enclosing] holds the rows around [plan], innermost first, when [plan]
   is a subquery. The annotation makes [eval_in] polymorphic in the
   continuation's result inside its own body: a subquery runs with a
   continuation of its own, whose result differs from the enclosing plan's.
   Operators other than filter and join get recursors that already carry
   [enclosing], so they need not know about it.

   [write_transaction] is [Some transaction] when the caller came through
   [eval_write], and is the same transaction typed as one that can write. The
   write operators take it instead of [transaction].

   [work_counts] is the same for the whole query, subqueries included. *)
let rec eval_in :
    'perm 'a.
    work_counts:Work_counts.t ->
    enclosing:Row.t list ->
    write_transaction:[ `Read | `Write ] Storage.Engine.transaction option ->
    ('perm, 'a) Eval_recurse.eval =
 fun ~work_counts ~enclosing ~write_transaction environment transaction plan
     continue ->
  let eval = eval_in ~work_counts ~enclosing ~write_transaction in
  let eval_relation =
    eval_relation_in ~work_counts ~enclosing ~write_transaction
  in
  let eval_subquery : Eval_recurse.eval_subquery =
    {
      eval_subquery =
        (fun ~enclosing:subquery_enclosing subquery continue ->
          eval_relation_in ~work_counts ~enclosing:subquery_enclosing
            ~write_transaction environment transaction subquery continue);
    }
  in
  (* A write operator recurses with the write transaction, so it gets its own
     recursor instance at that transaction's type. *)
  let eval_writing = eval_in ~work_counts ~enclosing ~write_transaction in
  let require_write_transaction () =
    match write_transaction with
    | Some write_transaction -> write_transaction
    (* [Logical.required_access] reports [`Write] for every plan holding a
       write operator, and the caller routes such plans to [eval_write]. *)
    | None -> assert false
  in
  match (plan : Plan.Physical.t) with
  | Create_table { table_name; source } ->
      Eval_create_table.evaluate ~eval:eval_writing environment
        (require_write_transaction ())
        ~table_name ~source continue
  | CrossProduct { left; right } ->
      Eval_cross_product.evaluate ~eval_relation ~work_counts environment
        transaction ~left ~right continue
  | Drop_table { table_name } ->
      Eval_drop_table.evaluate environment
        (require_write_transaction ())
        ~table_name continue
  | Expression expression ->
      continue
        (Term.Scalar_value (Eval_expression.evaluate ~eval_subquery expression))
  | Filter { input; predicate } ->
      Eval_filter.evaluate ~eval_relation ~eval_subquery ~enclosing environment
        transaction ~input ~predicate continue
  | FullScan { table } ->
      Eval_full_scan.evaluate ~work_counts environment transaction table
        continue
  | IndexedNestedLoopJoin
      { outer; inner_table; outer_key_column; inner_position } ->
      Eval_indexed_nested_loop_join.evaluate ~eval_relation ~work_counts
        environment transaction ~outer ~inner_table ~outer_key_column
        ~inner_position continue
  | IndexLookup { table; key } ->
      Eval_index_lookup.evaluate ~work_counts environment transaction ~table
        ~key continue
  | Insert { table; source } ->
      Eval_insert.evaluate ~eval:eval_writing environment
        (require_write_transaction ())
        ~target_table:table ~source continue
  | NestedLoopJoin { left; right; predicate } ->
      Eval_nested_loop_join.evaluate ~eval_relation ~eval_subquery ~work_counts
        ~enclosing environment transaction ~left ~right ~predicate continue
  | Project { input; columns } ->
      Eval_project.evaluate ~eval_relation environment transaction ~input
        ~columns continue
  | Relation_literal { kind; rows } ->
      Eval_relation_literal.evaluate ~kind ~rows continue
  | Relation_type_literal kind -> continue (Term.Relation_kind kind)
  | Row_literal { fields } -> Eval_row_literal.evaluate fields continue
  | Row_type_literal row_kind -> continue (Term.Row_kind row_kind)
  | Tables -> Eval_tables.evaluate environment transaction continue
  | Type_op { input } ->
      Eval_type_op.evaluate environment transaction ~input continue
  | Requalify { input; qualifier } ->
      Eval_requalify.evaluate ~eval environment transaction ~input ~qualifier
        continue

(* CPS helper for internal recursion: a relational operator's sub-plan always
   produces a [Term.Relation_value]. The [Term.Relation_kind] arm only arises
   from the [Type_op] operator, which sits at the pipeline root and is never
   the input of another relational operator. *)
and eval_relation_in :
    'perm 'a.
    work_counts:Work_counts.t ->
    enclosing:Row.t list ->
    write_transaction:[ `Read | `Write ] Storage.Engine.transaction option ->
    ('perm, 'a) Eval_recurse.eval_relation =
 fun ~work_counts ~enclosing ~write_transaction environment transaction plan
     continue ->
  eval_in ~work_counts ~enclosing ~write_transaction environment transaction
    plan (function
    | Term.Relation_value relation -> continue relation
    | Term.Relation_kind _ | Term.Scalar_value _ | Term.Scalar_kind _
    | Term.Row_value _ | Term.Row_kind _ ->
        (* By construction relational sub-plans only ever produce relation
           values. Kinds arise from [Type_op]; the scalar and row arms have
           no constructors that wire into a relational sub-plan today. *)
        assert false)

let eval_read ?(work_counts = Work_counts.create ()) environment transaction
    plan continue =
  eval_in ~work_counts ~enclosing:[] ~write_transaction:None environment
    transaction plan continue

let eval_write ?(work_counts = Work_counts.create ()) environment transaction
    plan continue =
  eval_in ~work_counts ~enclosing:[] ~write_transaction:(Some transaction)
    environment transaction plan continue
