(** A binding operator for continuation-passing code.

    The evaluators and storage helpers take their continuation as their final
    argument, so evaluating several inputs in a row nests one closure inside
    another. With this module open, [let* value = action in body] means
    [action (fun value -> body)], which keeps such code flat:

    {[
    let* left = eval environment transaction left_plan in
    let* right = eval environment transaction right_plan in
    continue (combine left right)
    ]}

    The operator does nothing beyond that rewriting. In particular it doesn't
    sequence effects or handle errors: an exception raised inside [body]
    propagates through [action] as it would without the syntax. *)

val ( let* ) :
  (('value -> 'result) -> 'result) -> ('value -> 'result) -> 'result
(** [( let* ) action continue] is [action continue]. *)
