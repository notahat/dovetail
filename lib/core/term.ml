type 'tag t =
  | Scalar_value of Scalar.value
  | Scalar_kind of Scalar.kind
  | Row_value of Row.t
  | Row_kind of Row.kind
  | Relation_value of 'tag Relation.t
  | Relation_kind of Relation.kind
  constraint 'tag = [< `Set | `Bag ]

type kind =
  | Scalar of Scalar.kind
  | Row of Row.kind
  | Relation of Relation.kind
  | Kind of kind
