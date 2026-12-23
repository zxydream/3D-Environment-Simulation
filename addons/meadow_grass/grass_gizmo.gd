@tool
extends EditorNode3DGizmoPlugin
## 在编辑器里画出草地范围和互动体足印，方便点选。


func _init() -> void:
	# 始终画在最前面：贴合起伏地形时，范围框不会被地面或草挡住
	create_material("field", Color(0.45, 0.85, 0.30), false, true)
	create_material("body", Color(1.0, 0.72, 0.25), false, true)


func _get_gizmo_name() -> String:
	return "MeadowGrass"


func _has_gizmo(node: Node3D) -> bool:
	return node is GrassField3D or node is GrassInteractor3D


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var node := gizmo.get_node_3d()
	var lines: PackedVector3Array = node.get_outline()
	if lines.is_empty():
		return
	gizmo.add_lines(lines, get_material("field" if node is GrassField3D else "body", gizmo))
	gizmo.add_collision_segments(lines)
