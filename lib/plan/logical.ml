open Dovetail_core

type t =
  | Scan of { table_name : string; written_as : string }
  | Restrict of { input : t; predicate : t Expression.t; written_as : string }
  | Project of {
      input : t;
      entries : Projection.entry list;
      written_as : string;
    }
  | Cross_product of { left : t; right : t; written_as : string }
  | Relation_literal of { kind : Relation.kind; rows : Scalar.value list list }
  | Insert of { table_name : string; source : t }
  | Requalify of { input : t; qualifier : string }
  | Type_of of { input : t }
  | Expression of t Expression.t
  | Drop_table of { table_name : string }
  | Create_index of { table_name : string; attribute_name : string }
  | Create_table of {
      table_name : string;
      source : t;
      generated_attribute : string option;
    }
  | Row_literal of {
      attribute_values : (Row.attribute_reference * Scalar.value) list;
    }
  | Relation_type_literal of Relation.kind
  | Row_type_literal of Row.kind
  | Tables

(* The stronger of two accesses: [`Write] if either writes. *)
let access_max left right =
  match (left, right) with `Write, _ | _, `Write -> `Write | _ -> `Read

(* Walks a plan and reports the strongest transaction access any operator
   in it needs. [Insert], [Create_table], [Create_index] and [Drop_table]
   write; every other operator threads its inputs' access through unchanged. *)
let rec required_access = function
  | Scan _ -> `Read
  | Restrict { input; _ } -> required_access input
  | Project { input; _ } -> required_access input
  | Cross_product { left; right } ->
      access_max (required_access left) (required_access right)
  | Relation_literal _ -> `Read
  | Insert { source; _ } -> access_max `Write (required_access source)
  | Requalify { input; _ } -> required_access input
  | Type_of { input } -> required_access input
  | Expression _ -> `Read
  | Row_literal _ -> `Read
  | Relation_type_literal _ | Row_type_literal _ -> `Read
  | Create_index _ | Drop_table _ -> `Write
  | Create_table { source; _ } -> access_max `Write (required_access source)
  | Tables -> `Read

(* [row_kind]'s attribute names, comma-separated, for a plan's one-line form. *)
let attribute_names (row_kind : Row.kind) =
  String.concat ", "
    (List.map (fun (attribute : Row.attribute) -> attribute.name) row_kind)

(* Pretty-print [plan] starting at [indent] levels of two-space indentation.
   Mirrors [Physical.format_at]: one header line per operator, inputs
   indented one level deeper. Long, like
   [Physical.format_at], because it is one dispatch over the constructors,
   each arm a single [fprintf] tailored to its operator's parameters. *)
let rec format_at formatter indent plan =
  let prefix = String.make (indent * 2) ' ' in
  match plan with
  | Scan { table_name; _ } ->
      Format.fprintf formatter "%sScan(%s)@\n" prefix table_name
  | Restrict { input; predicate } ->
      Format.fprintf formatter "%sRestrict(%a)@\n" prefix Expression.format
        predicate;
      format_at formatter (indent + 1) input;
      format_subqueries formatter (indent + 1) predicate
  | Project { input; entries } ->
      Format.fprintf formatter "%sProject(%a)@\n" prefix
        Projection.format_entries entries;
      format_at formatter (indent + 1) input
  | Cross_product { left; right } ->
      Format.fprintf formatter "%sCross_product@\n" prefix;
      format_at formatter (indent + 1) left;
      format_at formatter (indent + 1) right
  | Relation_literal { kind; rows } ->
      Format.fprintf formatter "%sRelation_literal(attributes=%s, rows=%d)@\n"
        prefix
        (attribute_names kind.row_kind)
        (List.length rows)
  | Insert { table_name; source } ->
      Format.fprintf formatter "%sInsert(%s)@\n" prefix table_name;
      format_at formatter (indent + 1) source
  | Requalify { input; qualifier } ->
      Format.fprintf formatter "%sRequalify(%s)@\n" prefix qualifier;
      format_at formatter (indent + 1) input
  | Type_of { input } ->
      Format.fprintf formatter "%sType_of@\n" prefix;
      format_at formatter (indent + 1) input
  | Expression expression ->
      Format.fprintf formatter "%sExpression(%a)@\n" prefix Expression.format
        expression;
      format_subqueries formatter (indent + 1) expression
  | Row_literal { attribute_values } ->
      let format_attribute formatter (reference, value) =
        Format.fprintf formatter "%s=%a"
          (Row.attribute_reference_to_string reference)
          Scalar.format value
      in
      let separator formatter () = Format.pp_print_string formatter ", " in
      Format.fprintf formatter "%sRow_literal(%a)@\n" prefix
        (Format.pp_print_list ~pp_sep:separator format_attribute)
        attribute_values
  | Relation_type_literal kind ->
      Format.fprintf formatter "%sRelation_type_literal(attributes=%s)@\n"
        prefix
        (attribute_names kind.row_kind)
  | Row_type_literal row_kind ->
      Format.fprintf formatter "%sRow_type_literal(attributes=%s)@\n" prefix
        (attribute_names row_kind)
  | Create_index { table_name; attribute_name } ->
      Format.fprintf formatter "%sCreate_index(%s, %s)@\n" prefix table_name
        attribute_name
  | Drop_table { table_name } ->
      Format.fprintf formatter "%sDrop_table(%s)@\n" prefix table_name
  | Create_table { table_name; source; generated_attribute } ->
      Format.fprintf formatter "%sCreate_table(%s%s)@\n" prefix table_name
        (match generated_attribute with
        | None -> ""
        | Some attribute_name -> ", generated=" ^ attribute_name);
      format_at formatter (indent + 1) source
  | Tables -> Format.fprintf formatter "%sTables@\n" prefix

(* Print each subquery in [expression] as a [subquery:] line at [indent],
   with its plan one level deeper, so an operator's subqueries follow its
   inputs. *)
and format_subqueries formatter indent expression =
  let prefix = String.make (indent * 2) ' ' in
  List.iter
    (fun subquery ->
      Format.fprintf formatter "%ssubquery:@\n" prefix;
      format_at formatter (indent + 1) subquery)
    (Expression.subqueries expression)

let format formatter plan = format_at formatter 0 plan
