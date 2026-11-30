module Storage = Dovetail_storage
open Dovetail_core

(* Look [key] up in the table and hand [continue] a relation whose [value]
   seq has either one element (the row) or zero (no row at that key). The seq
   is [Seq.empty] or [Seq.return _] -- a regular OCaml seq, not a live cursor
   -- so there is no resource scope to keep open across [continue]; the
   relation can safely be consumed at any point. *)
let evaluate ({ environment; transaction; work_counts; _ } : _ Eval_context.t)
    ~table ~key continue =
  let stored_table = Table_access.find_table environment transaction table in
  let value =
    match Table_access.lookup_row ~work_counts stored_table transaction key with
    | None -> Seq.empty
    | Some row -> Seq.return row
  in
  continue
    (Term.Relation_value
       ({ kind = Storage.Table.kind stored_table; value }
         : [ `Set | `Bag ] Relation.t))
