@tool
extends EditorPlugin
## 插件本体只负责编辑器里的选框显示；不启用插件，草地节点也能正常使用。

var _gizmo: EditorNode3DGizmoPlugin


func _enter_tree() -> void:
	_gizmo = preload("grass_gizmo.gd").new()
	add_node_3d_gizmo_plugin(_gizmo)


func _exit_tree() -> void:
	remove_node_3d_gizmo_plugin(_gizmo)
