open Dovetail_core

type t =
  | Name of string
  | Qualified_name of { qualifier : string; name : string }
  | Literal of Scalar.value
  | Compare of {
      left : t;
      operator : Expression.comparison_operator;
      right : t;
    }
  | And of t * t
  | Or of t * t
  | Not of t
  | In of { value : t; subquery : t }
  | Default of { value : t; default : t }
  | Call of { name : string; arguments : argument list }
  | Row of attribute_value list
  | Relation of {
      rows : attribute_value list list;
      key : Row.attribute_reference list;
    }
  | Positional_relation of {
      heading : heading_attribute list;
      key : Row.attribute_reference list;
      rows : Scalar.value list list;
    }
  | Row_type of attribute_type list
  | Relation_type of {
      attribute_types : attribute_type list;
      key : Row.attribute_reference list;
    }
  | As of { value : t; name : string }

and argument = { label : string option; value : t }
and attribute_value = Row.attribute_reference * Scalar.value
and attribute_type = Row.attribute_reference * Scalar.kind

and heading_attribute = {
  reference : Row.attribute_reference;
  kind : Scalar.kind option;
}
