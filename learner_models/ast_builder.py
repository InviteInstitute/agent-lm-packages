"""
Parses a VEX workspace XML into an AST-ish dict that the distance code can work
with.

The shape it spits out ({nodes, edges, roots}) is deliberately the same one the
training pipeline used, so the APTED distance computed here lines up with the
numbers the model was trained on. Don't change the shape without checking that.
"""
import xml.etree.ElementTree as ET

from log_parser_delta_engine.liveness import (  # noqa: F401 (extract_workspace_xml is public API)
    extract_workspace_xml,
    procedure_name,
    value_input,
)


def _strip_namespace(elem):
    # iter() walks the whole tree without recursion (Blockly nests every next
    # block inside the previous one, so a long program is a very deep tree).
    for el in elem.iter():
        if "}" in el.tag:
            el.tag = el.tag.split("}", 1)[1]


def _parse_xml_string(xml_string):
    root = ET.fromstring(xml_string)
    _strip_namespace(root)
    return root


def _get_immediate_fields(block_elem):
    fields = {}
    for child in block_elem:
        if child.tag == "field":
            name = child.attrib.get("name")
            if name:
                fields[name] = (child.text or "").strip()
    return fields


def _shadow_fields(slot, shadow):
    """(SLOT.FIELD, text) for every field in a shadow and in the shadows inside it."""
    out, pending = [], [(slot, shadow)]
    while pending:
        prefix, el = pending.pop()
        for child in el:
            if child.tag == "field" and child.get("name"):
                out.append((f"{prefix}.{child.get('name')}", child.text))
            elif child.tag == "value":
                inner = value_input(child)
                if inner is not None and inner.tag == "shadow":
                    pending.append((f"{prefix}.{child.get('name')}", inner))
    return out


def _typed_in_fields(block_elem):
    """What a block runs with that is not one of its own fields.

    A shadow is not a node, so the value it holds (a number, some text, a dropdown
    default, and the same for any shadow inside it) is copied onto the block that
    owns the slot, as a field named SLOT.FIELD. Changing drive 100 to 150 is then one
    field change. A shadow hidden behind a connected block is not what runs, so it is
    skipped. A real literal block (one dragged into the slot) is already a node with
    its own field, so it is not copied up and an edit to it still costs 1, not 2.

    Which My Block a call runs lives in a <mutation>, so it is copied onto
    procedures_call and procedures_definition as a PROCCODE field. Otherwise calls to
    two different My Blocks look identical."""
    added = []
    name = procedure_name(block_elem)
    if name:
        added.append(("PROCCODE", name))
    for value in block_elem.findall("value"):
        inner = value_input(value)
        if inner is not None and inner.tag == "shadow":
            added.extend(_shadow_fields(value.get("name"), inner))
    return added


def _get_block_node_info(block_elem):
    fields = _get_immediate_fields(block_elem)
    for key, text in _typed_in_fields(block_elem):
        fields[key] = (text or "").strip()
    return {
        "id": block_elem.attrib.get("id"),
        "type": block_elem.attrib.get("type", "unknown"),
        "fields": fields,
    }


def _find_child_blocks(container_elem):
    return [child for child in container_elem if child.tag == "block"]


def xml_to_block_ast(xml_string):
    """Parse workspace XML into {nodes, edges, roots}. nodes maps a block id to its
    type and fields, edges record the parent/child links (tagged by connection kind,
    value/statement/next, plus the slot), and roots lists the top-level blocks. A
    shadow is not a node: the values it holds become fields of the block that owns
    its slot (see _typed_in_fields). Blank or malformed input returns an empty AST
    instead of raising."""
    if not xml_string:
        return {"nodes": {}, "edges": [], "roots": []}

    try:
        root = _parse_xml_string(xml_string)
    except (ET.ParseError, ValueError):  # ValueError: lone surrogates
        return {"nodes": {}, "edges": [], "roots": []}
    return root_to_block_ast(root)


def root_to_block_ast(root):
    """xml_to_block_ast for a workspace that is already parsed, with namespaces
    stripped."""
    nodes, edges, roots = {}, [], []

    def register(block_elem):
        info = _get_block_node_info(block_elem)
        bid = info["id"]
        # A repeated id (malformed or hand-edited XML) gets a fresh one: two
        # blocks sharing a node would wire a block under itself, a cycle.
        n = len(nodes)
        while not bid or bid in nodes:
            bid = f"generated_{n}"
            n += 1
        nodes[bid] = {"type": info["type"], "fields": info["fields"]}
        return bid

    def children_of(block_elem, current_id):
        """(element, parent_id, edge_type, slot, order) for each child block, in
        document order."""
        out = []
        for child in block_elem:
            if child.tag in ("next", "statement", "value"):
                slot_name = child.attrib.get("name") if child.tag != "next" else None
                nested = _find_child_blocks(child)
                for i, nb in enumerate(nested):
                    out.append((nb, current_id, child.tag, slot_name, i))
        return out

    # Pre-order walk with an explicit stack. The order (and so the generated ids
    # and edge order) is exactly what the recursive version produced, but a long
    # program no longer costs a stack frame per block.
    pending = []
    for child in reversed(list(root)):
        if child.tag == "block":
            pending.append((child, None, None, None, 0))
    while pending:
        block_elem, parent_id, edge_type, slot, order = pending.pop()
        current_id = register(block_elem)
        if parent_id is None:
            roots.append(current_id)
        else:
            edges.append({
                "source": parent_id, "target": current_id,
                "edge_type": edge_type, "slot": slot, "order": order,
            })
        pending.extend(reversed(children_of(block_elem, current_id)))

    return {"nodes": nodes, "edges": edges, "roots": roots}
