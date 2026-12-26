open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

let evaluate ({ environment; transaction; _ } : _ Eval_context.t) ~input
    continue =
  let find_row_count table_name =
    Option.get
      (Storage.Table.find_row_count environment transaction ~table_name)
  in
  (* Only the declaration is used here, but a table summary needs a row count
     too. The count is [lazy], so it isn't looked up unless something asks for
     it, and nothing does when working out a type. *)
  let find_table table_name : Plan.Table_summary.t option =
    Storage.Table.find environment transaction ~table_name
    |> Option.map (fun table : Plan.Table_summary.t ->
        {
          declaration = Storage.Table.declaration table;
          row_count = lazy (find_row_count table_name);
        })
  in
  match Plan.Physical.term_kind_of ~find_table input with
  | Scalar scalar_kind -> continue (Term.Scalar_kind scalar_kind)
  | Row row_kind -> continue (Term.Row_kind row_kind)
  | Relation relation_kind -> continue (Term.Relation_kind relation_kind)
  (* Lower rejects a [type] over a type, so [input] never yields a kind. *)
  | Kind _ -> assert false
