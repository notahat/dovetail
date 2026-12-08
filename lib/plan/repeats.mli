(** Repeated items in a list.

    The checks and kind derivations in this library often need a list's items
    without repeats (a key attribute named twice counts once) or the repeats
    themselves (a projection that names an attribute twice is an error). Items
    are compared with structural equality, or by a key the caller picks. Each
    function keeps the order of the list it's given and takes quadratic time,
    which suits the short lists of attributes and keys it's used on. *)

val remove : 'item list -> 'item list
(** [remove items] keeps the first occurrence of each item in [items], in order.
*)

val remove_by : key:('item -> 'key) -> 'item list -> 'item list
(** [remove_by ~key items] keeps the first of the items in [items] with each
    [key], in order. *)

val find : 'item list -> 'item list
(** [find items] lists every occurrence of an item after its first, in order, so
    an item that appears three times is listed twice. Distinct items give the
    empty list. *)
