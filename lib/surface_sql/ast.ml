open Dovetail_core

type expression =
  | Literal of Scalar.value
  | Column of Row.attribute_reference
  | Compare of {
      left : expression;
      operator : Expression.comparison_operator;
      right : expression;
    }
  | And of expression * expression
  | Or of expression * expression
  | Not of expression

type select_item =
  | Named_column of { column : Row.attribute_reference; alias : string option }
  | Every_column_of of string

type select_list = All | Columns of select_item list
type from_item = { table_name : string; alias : string option }

type table_reference =
  | Table of from_item
  | Join of {
      left : table_reference;
      right : from_item;
      condition : expression;
    }
  | Cross_join of { left : table_reference; right : from_item }

type t =
  | Select of {
      select_list : select_list;
      from : table_reference list;
      where : expression option;
    }
