type t =
  | Name of string
  | Qualified_name of { qualifier : string; name : string }
  | Literal of Dovetail_core.Scalar.value
  | Compare of {
      left : t;
      operator : Dovetail_core.Expression.comparison_op;
      right : t;
    }
  | And of t * t
  | Or of t * t
  | Not of t
  | Call of { name : string; arguments : argument list }
  | Row of field list
  | Relation of field list list
  | Positional_relation of {
      heading : heading_attribute list;
      rows : Dovetail_core.Scalar.value list list;
    }

and argument = { label : string option; value : t }
and field = Dovetail_core.Row.column_reference * Dovetail_core.Scalar.value

and heading_attribute = {
  attribute : Dovetail_core.Row.column_reference;
  kind : Dovetail_core.Scalar.kind option;
  is_key : bool;
}
