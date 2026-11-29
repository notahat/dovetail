type t =
  | Name of string
  | Qualified_name of { qualifier : string; name : string }
  | Literal of Dovetail_core.Scalar.value
  | Compare of {
      left : t;
      operator : Dovetail_core.Expression.comparison_operator;
      right : t;
    }
  | And of t * t
  | Or of t * t
  | Not of t
  | In of { value : t; subquery : t }
  | Call of { name : string; arguments : argument list }
  | Row of field list
  | Relation of field list list
  | Positional_relation of {
      heading : heading_attribute list;
      rows : Dovetail_core.Scalar.value list list;
    }
  | Row_type of attribute_type list
  | Relation_type of {
      attribute_types : attribute_type list;
      key : Dovetail_core.Row.column_reference list;
    }
  | As of { value : t; name : string }

and argument = { label : string option; value : t }
and field = Dovetail_core.Row.column_reference * Dovetail_core.Scalar.value

and attribute_type =
  Dovetail_core.Row.column_reference * Dovetail_core.Scalar.kind

and heading_attribute = {
  attribute : Dovetail_core.Row.column_reference;
  kind : Dovetail_core.Scalar.kind option;
  is_key : bool;
}
