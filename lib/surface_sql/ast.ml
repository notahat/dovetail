open Dovetail_core

type expression =
  | Literal of Scalar.value
  | Column of Row.column_reference
  | Compare of {
      left : expression;
      operator : Expression.comparison_operator;
      right : expression;
    }
  | And of expression * expression
  | Or of expression * expression
  | Not of expression

type select_list = All | Columns of Row.column_reference list

type t =
  | Select of {
      select_list : select_list;
      from : string list;
      where : expression option;
    }
