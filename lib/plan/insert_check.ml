open Dovetail_core
open Typecheck_error

(* Symmetric difference of [expected] and [actual] as two lists: the names
   in [expected] but not in [actual] and the names in [actual] but not in
   [expected]. Each result preserves the order of its source list. *)
let multiset_difference ~expected ~actual =
  let missing = List.filter (fun name -> not (List.mem name actual)) expected in
  let extra = List.filter (fun name -> not (List.mem name expected)) actual in
  (missing, extra)

(* Check that no two of [source_row_kind]'s fields share a bare name, since
   insert matches columns by bare name. Emits one [Insert_repeated_column]
   per repeated name. *)
let check_repeated_columns ~table_name ~(source_row_kind : Row.kind) :
    Typecheck_error.t list =
  List.map
    (fun column -> Insert_repeated_column { table_name; column })
    (Row.repeated_bare_names source_row_kind)

(* Check that [source_row_kind]'s bare names are a permutation of
   [target_kind]'s. Emits a single [Insert_column_mismatch] carrying both
   halves of the symmetric difference, so the renderer can produce one
   combined message rather than splitting the report into two passes. *)
let check_columns ~table_name ~(target_kind : Relation.kind)
    ~(source_row_kind : Row.kind) : Typecheck_error.t list =
  let target_column_names =
    List.map (fun (field : Row.field) -> field.name) target_kind.row_kind
  in
  let source_column_names =
    List.map (fun (field : Row.field) -> field.name) source_row_kind
  in
  let missing, extra =
    multiset_difference ~expected:target_column_names
      ~actual:source_column_names
  in
  if missing = [] && extra = [] then []
  else [ Insert_column_mismatch { table_name; missing; extra } ]

(* Check that each field in [source_row_kind] has the same scalar kind as
   the target column with the same bare name. Emits one
   [Insert_kind_mismatch] per mismatching column, in source row-order.

   Precondition: column names have already agreed via [check_columns], so
   every source field has a matching target field. *)
let check_value_kinds ~table_name ~(target_kind : Relation.kind)
    ~(source_row_kind : Row.kind) : Typecheck_error.t list =
  List.filter_map
    (fun (source_field : Row.field) ->
      let target_field =
        List.find
          (fun (field : Row.field) -> field.name = source_field.name)
          target_kind.row_kind
      in
      if source_field.kind = target_field.kind then None
      else
        Some
          (Insert_kind_mismatch
             {
               table_name;
               column = source_field.name;
               expected = target_field.kind;
               actual = source_field.kind;
             }))
    source_row_kind

(* Errors from matching [source_row_kind] against [target_kind] by bare
   name, qualifiers ignored: repeated bare names first, then the column set,
   then per-column kinds. Each check runs only when the one before it
   passed, since comparing mismatched names produces noise. *)
let check_source_columns ~table_name ~target_kind ~source_row_kind =
  let repeated_errors = check_repeated_columns ~table_name ~source_row_kind in
  if repeated_errors <> [] then repeated_errors
  else
    let column_errors =
      check_columns ~table_name ~target_kind ~source_row_kind
    in
    if column_errors <> [] then column_errors
    else check_value_kinds ~table_name ~target_kind ~source_row_kind

let check ~(catalog : Catalog.kind) ~table ~(source : Logical.t)
    ~is_source_clean : Typecheck_error.t list =
  match List.assoc_opt table catalog.relation_kinds with
  | None -> [ Unknown_table { operator = "insert"; table_name = table } ]
  | Some target_kind -> (
      let check_source_row_kind source_row_kind =
        if is_source_clean then
          check_source_columns ~table_name:table ~target_kind ~source_row_kind
        else []
      in
      match Plan_kind.derive ~catalog source with
      | Relation source_kind -> check_source_row_kind source_kind.row_kind
      | Row source_row_kind -> check_source_row_kind source_row_kind
      | Scalar _ | Catalog _ | Kind _ -> [])
