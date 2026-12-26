(** A range of rows, among rows sorted by some of their attributes in order.

    The range gives a value for each of the first few attributes, then limits on
    the next one. Rows sorted by [book_id] and then [member_id] have all of one
    book's rows together, in order of member. So [book_id = 1] is a range, and
    so is [book_id = 1 and member_id > 5]. [member_id = 5] isn't, because its
    rows are spread through all the books.

    A range says nothing about what sorts the rows. For a stored table it's one
    of the table's indexes, as {!Index} describes. Whoever makes a range must
    take its attributes from the start of that order, without gaps. *)

type limit = {
  value : Scalar.value;  (** Never [None], which has no place in an order. *)
  is_included : bool;  (** Whether rows with exactly [value] are in the range. *)
}
(** One end of a range. *)

type limits = {
  attribute_name : string;
  lower : limit option;  (** [None] if the range has no lower end. *)
  upper : limit option;  (** [None] if the range has no upper end. *)
}
(** Limits on the values of one attribute. A lower limit above the upper one is
    allowed, and gives a range with no rows. *)

type t = {
  equalities : (string * Scalar.value) list;
      (** The bare names of the first attributes, in order, each with the value
          that rows in the range have. *)
  limits : limits option;
      (** Limits on the attribute after those, if it has any. *)
}

val attribute_names : t -> string list
(** [attribute_names range] is the bare names of the attributes [range] gives
    values or limits for, in order. *)

val to_string : t -> string
(** [to_string range] is [range] as a plan shows it, with values as RA writes
    them, as in [book_id=1, member_id>=2, member_id<5]. *)
