open Dovetail_core

type rung = Scalar | Row | Relation | Catalog | Kind

let has_same_column (row_kind : Row.kind) (field : Row.field) =
  List.exists
    (fun (candidate : Row.field) ->
      candidate.qualifier = field.qualifier && candidate.name = field.name)
    row_kind

let empty_relation_kind : Relation.kind = { row_kind = []; refinements = [] }

(* [row_kind] with every qualifier replaced by [qualifier], or [row_kind]
   unchanged when that would make two fields collide. [Requalify]'s own
   check reports the collision. *)
let requalify_or_keep ~qualifier row_kind =
  Result.value (Row.requalify_kind ~qualifier row_kind) ~default:row_kind

(* The degraded kinds work for downstream column-lookup checks: any reference
   resolved against one either matches a real available column or surfaces
   its own [Unresolved_column] error.

   A [Requalify] over something other than a relation or row degrades to an
   empty relation, after reporting its own rung error. A [CrossProduct] whose
   sides share columns degrades by dropping the right side's copies, so later
   column lookups still find each column exactly once. *)
let rec derive ~(catalog : Catalog.kind) (plan : Logical.t) : Term.kind =
  match plan with
  | Scan { table } ->
      Relation
        (Option.value
           (List.assoc_opt table catalog.relation_kinds)
           ~default:empty_relation_kind)
  | Restrict { input; _ } -> Relation (derive_relation ~catalog input)
  | Project { input; columns } ->
      Relation (derive_projection ~catalog ~input ~columns)
  | CrossProduct { left; right } ->
      let left_row_kind = (derive_relation ~catalog left).row_kind in
      let right_row_kind = (derive_relation ~catalog right).row_kind in
      let right_only_fields =
        List.filter
          (fun field -> not (has_same_column left_row_kind field))
          right_row_kind
      in
      Relation
        { row_kind = left_row_kind @ right_only_fields; refinements = [] }
  | Relation_literal { kind; rows = _ } -> Relation kind
  | Insert _ -> Relation Result_kind.insert
  | Requalify { input; qualifier } -> (
      match derive ~catalog input with
      | Relation input_kind ->
          Relation
            {
              row_kind = requalify_or_keep ~qualifier input_kind.row_kind;
              refinements = input_kind.refinements;
            }
      | Row row_kind -> Row (requalify_or_keep ~qualifier row_kind)
      | Scalar _ | Catalog _ | Kind _ -> Relation empty_relation_kind)
  | Drop_table _ -> Relation Result_kind.drop_table
  | Create_table _ -> Relation Result_kind.create_table
  | Tables _ -> Relation Result_kind.tables
  (* An expression whose kind is unknown has an error of its own, so the
     [Bool] stand-in only keeps it at the scalar rung. *)
  | Expression expression ->
      Scalar
        (Option.value
           (expression_kind ~catalog ~scope:[] expression)
           ~default:Scalar.Bool)
  | Row_literal { fields } -> Row (Row.kind_of_fields fields)
  | Catalog_source -> Catalog catalog
  | Relation_type_literal kind -> Kind (Relation kind)
  | Row_type_literal row_kind -> Kind (Row row_kind)
  | Type_op { input } -> Kind (derive ~catalog input)

(* A [join] over a row derives its [Restrict]'s input kind through the
   [CrossProduct] whose left side is the row, which is why a non-relation
   gives the empty kind rather than failing. *)
and derive_relation ~catalog plan : Relation.kind =
  match derive ~catalog plan with
  | Relation kind -> kind
  | Scalar _ | Row _ | Catalog _ | Kind _ -> empty_relation_kind

(* A [Project]'s kind, which [Projection.resolve] computes only when every
   reference resolves; otherwise the empty kind. A result attribute that
   repeats an earlier one's qualifier and name is dropped, so later lookups
   find each attribute exactly once. *)
and derive_projection ~catalog ~input ~columns : Relation.kind =
  let input_kind = derive_relation ~catalog input in
  let resolves reference =
    Result.is_ok (Row.find_field input_kind.row_kind reference)
  in
  if not (List.for_all resolves (Projection.references columns)) then
    empty_relation_kind
  else
    let projected_kind, _project_row = Projection.resolve input_kind columns in
    let add_if_new row_kind field =
      if has_same_column row_kind field then row_kind else row_kind @ [ field ]
    in
    {
      projected_kind with
      row_kind = List.fold_left add_if_new [] projected_kind.row_kind;
    }

and expression_kind ~catalog ~scope (expression : Logical.t Expression.t) :
    Scalar.kind option =
  match expression with
  | Literal value -> Some (Scalar.kind_of value)
  | Column reference -> (
      match Row.find_in_scope scope reference with
      | Ok { field; _ } -> Some field.kind
      | Error _ -> None)
  | Compare _ | And _ | Or _ | Not _ | Exists _ | In _ -> Some Scalar.Bool
  | Only subquery -> (
      match
        ( Logical.required_access subquery,
          (derive_relation ~catalog subquery).row_kind )
      with
      | `Read, [ attribute ] -> Some attribute.kind
      | `Read, _ | `Write, _ -> None)

let classify ~catalog plan : rung =
  match derive ~catalog plan with
  | Scalar _ -> Scalar
  | Row _ -> Row
  | Relation _ -> Relation
  | Catalog _ -> Catalog
  | Kind _ -> Kind
