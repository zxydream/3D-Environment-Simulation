@tool
extends EditorNode3DGizmoPlugin
## 在编辑器里画出火能蔓延到的范围。


func _init() -> void:
	create_material("area", Color(1.0, 0.55, 0.20), false, true)


func _get_gizmo_name() -> String:
	return "FireHeat"


func _has_gizmo(node: Node3D) -> bool:
	return node is HeatField3D


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	gizmo.add_lines(gizmo.get_node_3d().get_outline(), get_material("area", gizmo))
