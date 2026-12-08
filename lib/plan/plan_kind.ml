open Dovetail_core

type rung = Scalar | Row | Relation | Kind

let has_same_attribute (row_kind : Row.kind) (attribute : Row.attribute) =
  List.exists
    (fun (candidate : Row.attribute) ->
      candidate.qualifier = attribute.qualifier
      && candidate.name = attribute.name)
    row_kind

type expression_kind = Of_kind of Scalar.kind | Untyped_none | Unknown

let empty_relation_kind : Relation.kind = { row_kind = []; refinements = [] }

(* The degraded kinds work for downstream attribute-lookup checks: any reference
   resolved against one either matches a real available attribute or surfaces
   its own [Unresolved_attribute] error.

   A [Requalify] that would make two attributes collide keeps its input's kind.
   Its own check reports the collision.

   A [Requalify] over something other than a relation or row degrades to an
   empty relation, after reporting its own rung error. A [Cross_product] whose
   sides share attributes degrades by dropping the right side's copies, so later
   attribute lookups still find each attribute exactly once. *)
let rec derive ~(catalog : Catalog.schema) (plan : Logical.t) : Term.kind =
  match plan with
  | Scan { table_name } ->
      Relation
        (Option.value
           (List.assoc_opt table_name catalog.relation_kinds)
           ~default:empty_relation_kind)
  | Restrict { input; _ } -> Relation (derive_relation ~catalog input)
  | Project { input; attributes } ->
      Relation (derive_projection ~catalog ~input ~attributes)
  | Cross_product { left; right } ->
      let left_row_kind = (derive_relation ~catalog left).row_kind in
      let right_row_kind = (derive_relation ~catalog right).row_kind in
      let right_only_attributes =
        List.filter
          (fun attribute -> not (has_same_attribute left_row_kind attribute))
          right_row_kind
      in
      Relation (Relation.concatenated_kind left_row_kind right_only_attributes)
  | Relation_literal { kind; rows = _ } -> Relation kind
  | Insert _ -> Relation Result_kind.insert
  | Requalify { input; qualifier } -> (
      match derive ~catalog input with
      | Relation input_kind ->
          Relation
            (Result.value
               (Relation.requalify_kind ~qualifier input_kind)
               ~default:input_kind)
      | Row row_kind ->
          Row
            (Result.value
               (Row.requalify_kind ~qualifier row_kind)
               ~default:row_kind)
      | Scalar _ | Kind _ -> Relation empty_relation_kind)
  | Drop_table _ -> Relation Result_kind.drop_table
  | Create_table _ -> Relation Result_kind.create_table
  | Tables -> Relation Result_kind.tables
  (* An expression whose kind is unknown, or a bare [none], has an error of
     its own, so the [Bool] stand-in only keeps it at the scalar rung. *)
  | Expression expression -> (
      match expression_kind ~catalog ~scope:[] expression with
      | Of_kind kind -> Scalar kind
      | Untyped_none | Unknown -> Scalar Scalar.Bool)
  | Row_literal { attribute_values } ->
      Row (Row.kind_of_attribute_values attribute_values)
  | Relation_type_literal kind -> Kind (Relation kind)
  | Row_type_literal row_kind -> Kind (Row row_kind)
  | Type_op { input } -> Kind (derive ~catalog input)

(* A [join] over a row derives its [Restrict]'s input kind through the
   [Cross_product] whose left side is the row, which is why a non-relation
   gives the empty kind rather than failing. *)
and derive_relation ~catalog plan : Relation.kind =
  match derive ~catalog plan with
  | Relation kind -> kind
  | Scalar _ | Row _ | Kind _ -> empty_relation_kind

(* A [Project]'s kind, which [Projection.result_kind] computes only when every
   reference resolves; otherwise the empty kind. An entry for every attribute
   with a qualifier expands to the attributes [input] has, which may be none.
   A result attribute that repeats an earlier one's qualifier and name is
   dropped, so later lookups find each attribute exactly once. *)
and derive_projection ~catalog ~input ~attributes : Relation.kind =
  let input_kind = derive_relation ~catalog input in
  let attributes = Projection.expand input_kind.row_kind attributes in
  let resolves reference =
    Result.is_ok (Row.find_attribute input_kind.row_kind reference)
  in
  if not (List.for_all resolves (Projection.references attributes)) then
    empty_relation_kind
  else
    let projected_kind = Projection.result_kind input_kind attributes in
    {
      projected_kind with
      row_kind =
        Repeats.remove_by ~key:Row.reference_of_attribute
          projected_kind.row_kind;
    }

and expression_kind ~catalog ~scope (expression : Logical.t Expression.t) :
    expression_kind =
  match expression with
  | Literal Scalar.None -> Untyped_none
  | Literal value -> Of_kind (Scalar.kind_of value)
  | Attribute reference -> (
      match Row.find_in_scope scope reference with
      | Ok { attribute; _ } -> Of_kind attribute.kind
      | Error _ -> Unknown)
  | Compare _ | And _ | Or _ | Not _ | Exists _ | In _ -> Of_kind Scalar.Bool
  | Only subquery -> (
      match
        ( Logical.required_access subquery,
          (derive_relation ~catalog subquery).row_kind )
      with
      | `Read, [ attribute ] -> Of_kind attribute.kind
      | `Read, _ | `Write, _ -> Unknown)
  | Default { value; default } -> (
      match
        ( expression_kind ~catalog ~scope value,
          expression_kind ~catalog ~scope default )
      with
      | Of_kind (Optional _ as value_kind), Untyped_none -> Of_kind value_kind
      | Of_kind (Optional _ as value_kind), Of_kind default_kind
        when Scalar.accepts ~expected:value_kind default_kind ->
          Of_kind default_kind
      | _ -> Unknown)

let rung_of : Term.kind -> rung = function
  | Scalar _ -> Scalar
  | Row _ -> Row
  | Relation _ -> Relation
  | Kind _ -> Kind
