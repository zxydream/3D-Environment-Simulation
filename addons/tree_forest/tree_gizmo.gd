@tool
extends EditorNode3DGizmoPlugin
## 在编辑器里画出树林范围。


func _init() -> void:
	create_material("field", Color(0.30, 0.75, 0.35), false, true)


func _get_gizmo_name() -> String:
	return "TreeForest"


func _has_gizmo(node: Node3D) -> bool:
	return node is TreeField3D


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var lines: PackedVector3Array = gizmo.get_node_3d().get_outline()
	gizmo.add_lines(lines, get_material("field", gizmo))
	gizmo.add_collision_segments(lines)
