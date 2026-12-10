"""The tree that run scoring diffs. It is xml_to_block_ast over the code that runs,
with the values typed into it.

  * Only live code counts. A top-level stack is kept when log_parser_delta_engine's
    liveness rules say it runs (an enabled hat, or a My Block definition that live
    code calls), so the renderers and the scorer agree on what is an orphan.
  * Blocks that do nothing are dropped with everything inside them, and the block
    after each one moves up into its place. That is a disabled block (Blockly skips
    it and runs on) and a comment block. Disabling a block scores like deleting it,
    and adding or editing a comment block scores 0.
  * Typed-in values and which My Block a call runs count, the same way they do in
    xml_to_block_ast (see ast_builder._typed_in_fields).

Everything else Blockly writes that does not change what runs is already ignored
by the parser: block ids, positions, collapsed and inline state, block and workspace
comments, variable declarations and empty connections.
"""
import xml.etree.ElementTree as ET

from log_parser_delta_engine.liveness import (
    is_disabled,
    next_block,
    split_stacks,
    strip_namespaces,
)

from .ast_builder import root_to_block_ast

# Both comment blocks VEX writes into stacks (comment_multiline is in the starter
# projects). They hold only text.
COMMENT_BLOCKS = frozenset({"aim_other_comment", "comment_multiline"})


def _drop_inert(root):
    """Remove each disabled or comment block and splice its next chain into its place."""
    parent = {child: el for el in root.iter() for child in el}
    inert = [b for b in root.iter("block") if b in parent
             and (is_disabled(b) or b.get("type") in COMMENT_BLOCKS)]
    for block in inert:
        container = parent[block]
        after = next_block(block)
        container.remove(block)
        if after is not None:
            container.append(after)
            parent[after] = container


def scoring_ast(xml):
    """{nodes, edges, roots} for the live code in a workspace XML. Blank, malformed
    or hat-less input gives an empty tree."""
    try:
        root = strip_namespaces(ET.fromstring(xml)) if xml else None
    except (ET.ParseError, ValueError):  # ValueError: lone surrogates
        root = None
    if root is None:
        return {"nodes": {}, "edges": [], "roots": []}

    live = {id(el) for el in split_stacks(root)[0]}
    for el in list(root):
        if id(el) not in live:
            root.remove(el)
    _drop_inert(root)
    return root_to_block_ast(root)
