/// 工具的用途分类，编排器据此决定失败处理方式。
enum AgentToolKind { query, stage, camera, render, shot, export }

/// 提供给模型的工具定义。
class AgentToolDefinition {
  const AgentToolDefinition({
    required this.name,
    required this.description,
    required this.parameters,
    required this.kind,
    this.optional = false,
  });

  final String name;
  final String description;
  final Map<String, dynamic> parameters;
  final AgentToolKind kind;

  /// 刷新类非关键工具失败时不回滚、不要求模型修正。
  final bool optional;

  Map<String, dynamic> toOpenAiJson() {
    return {
      'type': 'function',
      'function': {
        'name': name,
        'description': description,
        'parameters': parameters,
      },
    };
  }
}

const List<String> agentStageAreas = [
  'USL',
  'USC',
  'USR',
  'CSL',
  'CS',
  'CSR',
  'DSL',
  'DSC',
  'DSR',
];

const List<String> agentFormations = [
  'LINE_HORIZONTAL',
  'LINE_VERTICAL',
  'DIAGONAL',
];

const List<String> agentFramings = [
  'CLOSE_UP',
  'MEDIUM',
  'FULL_BODY',
  'GROUP',
  'WIDE',
  'CUSTOM',
];

const List<String> agentAngles = ['EYE_LEVEL', 'HIGH', 'LOW', 'TOP_DOWN'];

const List<String> agentStepDirections = ['LEFT', 'RIGHT', 'FRONT', 'BACK'];

const List<String> agentActorPoses = [
  'STANDING',
  'SITTING_CROSS_LEGGED',
  'KNEELING_ONE_KNEE',
];

const List<String> agentHeightTiers = [
  'GIRL_155',
  'BOY_165',
  'WOMAN_175',
  'MAN_180',
];

/// P0 工具注册表。
const List<AgentToolDefinition> agentToolDefinitions = [
  AgentToolDefinition(
    name: 'get_stage_state',
    kind: AgentToolKind.query,
    description: '读取当前分镜的完整舞台状态。需要确认演员位置、视图模式或机位时使用。无参数。返回视图模式、演员列表与机位。',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'get_actor_list',
    kind: AgentToolKind.query,
    description: '读取当前分镜的演员标识、位置、朝向与颜色。涉及演员标签或走位前先调用。无参数。返回演员数组。',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'get_camera_state',
    kind: AgentToolKind.query,
    description: '读取当前分镜的机位状态。调整机位或确认取景前使用。无参数。返回视图模式与机位参数。',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'get_shot_list',
    kind: AgentToolKind.query,
    description: '读取全部分镜的序号、标题与激活状态。涉及分镜引用前先调用。无参数。返回激活分镜与分镜数组。',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'place_actors',
    kind: AgentToolKind.stage,
    description: '按队形放置一组新演员。需要新增演员时使用。参数：actors 演员标签数组，formation 队形，anchor 九宫格区域，spacing_m 间距，facing 朝向角度。返回创建的演员。',
    parameters: {
      'type': 'object',
      'properties': {
        'actors': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '要放置的演员标签',
        },
        'formation': {
          'type': 'string',
          'enum': agentFormations,
          'description': '队形，默认 LINE_HORIZONTAL',
        },
        'anchor': {
          'type': 'string',
          'enum': agentStageAreas,
          'description': '九宫格锚点，默认 CS',
        },
        'spacing_m': {'type': 'number', 'description': '演员间距（米）'},
        'facing': {'type': 'number', 'description': '朝向角度，0 度面向观众'},
      },
      'required': ['actors'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'move_actor',
    kind: AgentToolKind.stage,
    description: '移动单个演员到区域、绝对坐标、相对位移、行列格或整格步进。需要走位时使用。参数：actor 演员标签；target 含 area、point(x,z)、delta(dx,dz)、cell(column,row) 或 step(direction,count) 之一；facing 可选朝向。返回移动前后位置。',
    parameters: {
      'type': 'object',
      'properties': {
        'actor': {'type': 'string', 'description': '演员标签或标识'},
        'target': {
          'type': 'object',
          'properties': {
            'area': {'type': 'string', 'enum': agentStageAreas},
            'point': {
              'type': 'object',
              'properties': {
                'x': {'type': 'number'},
                'z': {'type': 'number'},
              },
              'required': ['x', 'z'],
              'additionalProperties': false,
            },
            'delta': {
              'type': 'object',
              'properties': {
                'dx': {'type': 'number'},
                'dz': {'type': 'number'},
              },
              'required': ['dx', 'dz'],
              'additionalProperties': false,
            },
            'cell': {
              'type': 'object',
              'properties': {
                'column': {
                  'type': 'integer',
                  'description': '列号，从 1 开始，沿 x 轴从左到右',
                },
                'row': {
                  'type': 'integer',
                  'description': '行号，从 1 开始，沿 z 轴从前到后',
                },
              },
              'required': ['column', 'row'],
              'additionalProperties': false,
            },
            'step': {
              'type': 'object',
              'properties': {
                'direction': {
                  'type': 'string',
                  'enum': agentStepDirections,
                  'description': '用户原话方向，不要自行按设置反转；复合方向（如“右前”）必须拆成两次调用，先左右再前后，不要因边界或当前行列省略任一分量；工具会换算并处理越界',
                },
                'count': {
                  'type': 'integer',
                  'description': '整格数，默认 1，必须大于等于 1',
                },
              },
              'required': ['direction'],
              'additionalProperties': false,
            },
          },
          'additionalProperties': false,
        },
        'facing': {'type': 'number', 'description': '移动后的朝向角度'},
      },
      'required': ['actor', 'target'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'move_actors',
    kind: AgentToolKind.stage,
    description: '一次移动多名演员，用于"所有人向后一步"这类群体走位。参数：actors 演员标签数组；target 含 area、point(x,z)、delta(dx,dz)、cell(column,row) 或 step(direction,count) 之一；facing 可选朝向。返回 moved 与 failed 两个列表，失败项不回滚已成功项。',
    parameters: {
      'type': 'object',
      'properties': {
        'actors': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '演员标签数组',
        },
        'target': {
          'type': 'object',
          'properties': {
            'area': {'type': 'string', 'enum': agentStageAreas},
            'point': {
              'type': 'object',
              'properties': {
                'x': {'type': 'number'},
                'z': {'type': 'number'},
              },
              'required': ['x', 'z'],
              'additionalProperties': false,
            },
            'delta': {
              'type': 'object',
              'properties': {
                'dx': {'type': 'number'},
                'dz': {'type': 'number'},
              },
              'required': ['dx', 'dz'],
              'additionalProperties': false,
            },
            'cell': {
              'type': 'object',
              'properties': {
                'column': {
                  'type': 'integer',
                  'description': '列号，从 1 开始，沿 x 轴从左到右',
                },
                'row': {
                  'type': 'integer',
                  'description': '行号，从 1 开始，沿 z 轴从前到后',
                },
              },
              'required': ['column', 'row'],
              'additionalProperties': false,
            },
            'step': {
              'type': 'object',
              'properties': {
                'direction': {
                  'type': 'string',
                  'enum': agentStepDirections,
                  'description': '用户原话方向，不要自行按设置反转；复合方向（如“右前”）必须拆成两次调用，先左右再前后，不要因边界或当前行列省略任一分量；工具会换算并处理越界',
                },
                'count': {
                  'type': 'integer',
                  'description': '整格数，默认 1，必须大于等于 1',
                },
              },
              'required': ['direction'],
              'additionalProperties': false,
            },
          },
          'additionalProperties': false,
        },
        'facing': {'type': 'number', 'description': '移动后的朝向角度'},
      },
      'required': ['actors', 'target'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'face_actor',
    kind: AgentToolKind.stage,
    description: '设置单个演员的朝向。需要转身面向观众或其他演员时使用。参数：actor 演员标签；facing 角度或 toward_actor 目标演员。返回演员新朝向。',
    parameters: {
      'type': 'object',
      'properties': {
        'actor': {'type': 'string'},
        'facing': {'type': 'number'},
        'toward_actor': {'type': 'string'},
      },
      'required': ['actor'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'clear_stage',
    kind: AgentToolKind.stage,
    description: '清空当前分镜的全部演员。需要重新布置或清场时使用。无参数。返回移除数量与回退后的机位。',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'set_view',
    kind: AgentToolKind.camera,
    description: '切换顶视图或机位视图。需要查看舞台平面或透视画面时使用。参数：view 为 TOP 或 CAMERA。返回当前视图模式。',
    parameters: {
      'type': 'object',
      'properties': {
        'view': {
          'type': 'string',
          'enum': ['TOP', 'CAMERA'],
        },
      },
      'required': ['view'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'set_camera',
    kind: AgentToolKind.camera,
    description: '设置取景目标与机位。需要特写、全景或调整机位时使用。参数：target 含 actor_labels、all_actors 或 stage；framing、angle、pitch_deg、yaw_deg、distance_m、fov_deg、follow。返回求解后的机位。',
    parameters: {
      'type': 'object',
      'properties': {
        'target': {
          'type': 'object',
          'properties': {
            'actor_labels': {
              'type': 'array',
              'items': {'type': 'string'},
            },
            'all_actors': {'type': 'boolean'},
            'stage': {'type': 'boolean'},
          },
          'additionalProperties': false,
        },
        'framing': {'type': 'string', 'enum': agentFramings},
        'angle': {
          'type': 'string',
          'enum': agentAngles,
          'description':
              'EYE_LEVEL 平视；HIGH 俯视（俯角 25-45°）；LOW 仰视；'
              'TOP_DOWN 仅用于用户明确要求“顶视”或“正上方俯拍”。',
        },
        'pitch_deg': {'type': 'number'},
        'yaw_deg': {'type': 'number'},
        'distance_m': {'type': 'number'},
        'fov_deg': {'type': 'number'},
        'follow': {'type': 'boolean'},
      },
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'refresh_view',
    kind: AgentToolKind.render,
    optional: true,
    description: '强制刷新当前视图。画面需要重绘时使用。无参数。无舞台副作用，返回渲染修订号。',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'create_shot',
    kind: AgentToolKind.shot,
    description: '新建分镜并自动激活。需要增加镜头时使用。参数：title 标题，note 备注，insert_after 插入位置引用，copy_state 是否复制当前舞台状态（默认 true）。返回新分镜。',
    parameters: {
      'type': 'object',
      'properties': {
        'title': {'type': 'string'},
        'note': {'type': 'string'},
        'insert_after': {
          'type': ['string', 'integer'],
          'description': '分镜序号或标题',
        },
        'copy_state': {'type': 'boolean'},
      },
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'update_shot',
    kind: AgentToolKind.shot,
    description:
        '修改分镜标题或备注。需要重命名分镜时使用。参数：shot_ref 序号或标题（省略时为激活分镜）、title、note。返回更新后的分镜。',
    parameters: {
      'type': 'object',
      'properties': {
        'shot_ref': {
          'type': ['string', 'integer'],
        },
        'title': {'type': 'string'},
        'note': {'type': 'string'},
      },
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'delete_shot',
    kind: AgentToolKind.shot,
    description:
        '删除分镜。需要去掉镜头时使用。参数：shot_ref 序号或标题。首次调用只返回待确认结果，用户在对话中明确确认后再调用同一工具完成删除。',
    parameters: {
      'type': 'object',
      'properties': {
        'shot_ref': {
          'type': ['string', 'integer'],
        },
      },
      'required': ['shot_ref'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'goto_shot',
    kind: AgentToolKind.shot,
    description: '切换激活分镜。需要编辑其他镜头时使用。参数：shot_ref 序号或标题。返回激活分镜；标题重名时要求澄清。',
    parameters: {
      'type': 'object',
      'properties': {
        'shot_ref': {
          'type': ['string', 'integer'],
        },
      },
      'required': ['shot_ref'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'reorder_shot',
    kind: AgentToolKind.shot,
    description: '调整分镜顺序。需要把某个镜头挪到其他位置时使用，不要用删除重建代替。参数：shot_ref 序号或标题，to_position 目标位置（从 1 开始）。返回重排后的分镜列表与激活分镜；越界或缺参时返回错误。',
    parameters: {
      'type': 'object',
      'properties': {
        'shot_ref': {
          'type': ['string', 'integer'],
        },
        'to_position': {'type': 'integer'},
      },
      'required': ['shot_ref', 'to_position'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'copy_stage_state',
    kind: AgentToolKind.shot,
    description: '把一帧的舞台状态整段复制到另一帧，用于"让第 2 帧沿用第 1 帧的舞台"。这是一次性复制快照，复制后两帧不再联动；确认语要说明是复制而非引用。参数：target_ref 目标分镜序号或标题，source_ref 来源分镜序号或标题。',
    parameters: {
      'type': 'object',
      'properties': {
        'target_ref': {
          'type': ['string', 'integer'],
        },
        'source_ref': {
          'type': ['string', 'integer'],
        },
      },
      'required': ['target_ref', 'source_ref'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'set_actor_pose',
    kind: AgentToolKind.stage,
    description: '设置一个或多个角色的姿态。参数：actors 角色标签数组；pose 为 STANDING（站立）、SITTING_CROSS_LEGGED（盘腿坐）、KNEELING_ONE_KNEE（单膝跪地）。用户说“蹲下”映射为单膝跪地，“坐下/盘腿坐”映射为盘腿坐，“站起来”映射为站立。只影响当前分镜。',
    parameters: {
      'type': 'object',
      'properties': {
        'actors': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'pose': {'type': 'string', 'enum': agentActorPoses},
      },
      'required': ['actors', 'pose'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'set_actor_platform',
    kind: AgentToolKind.stage,
    description: '设置一个或多个角色脚下的局部平台。参数：actors 角色标签数组；heightM 0–3 米，0 表示移除平台；smooth 为 true 时圆形、false 时矩形；connect 表示同高度多角色是否连接。无法连接时工具返回失败。平台只影响当前分镜。',
    parameters: {
      'type': 'object',
      'properties': {
        'actors': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'heightM': {'type': 'number'},
        'smooth': {'type': 'boolean'},
        'connect': {'type': 'boolean'},
      },
      'required': ['actors', 'heightM'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'set_actor_height',
    kind: AgentToolKind.stage,
    description: '设置一个或多个角色的身高档。参数：actors 角色标签数组；height_tier 为 GIRL_155（小少女155）、BOY_165（少年165）、WOMAN_175（成女175）、MAN_180（成男180）。修改项目角色档案，所有分镜同步。',
    parameters: {
      'type': 'object',
      'properties': {
        'actors': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'height_tier': {'type': 'string', 'enum': agentHeightTiers},
      },
      'required': ['actors', 'height_tier'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'set_actor_color',
    kind: AgentToolKind.stage,
    description: '设置一个或多个角色的颜色，可一次批量给同一颜色。参数：actors 角色标签数组；color 为 #RGB/#RRGGBB 或命名色（红、橙、黄、绿、青、蓝、紫、粉、黑、白、灰、棕、肤色）。修改项目角色档案，所有分镜同步。多个颜色要分多次调用。',
    parameters: {
      'type': 'object',
      'properties': {
        'actors': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'color': {'type': 'string'},
      },
      'required': ['actors', 'color'],
      'additionalProperties': false,
    },
  ),
  AgentToolDefinition(
    name: 'export_storyboard',
    kind: AgentToolKind.export,
    optional: true,
    description: '导出分镜表。用户要求导出时使用。参数：format 为 XLSX 或 ZIP，range 为 ALL 或 ACTIVE，include_thumbnail、include_note 控制列。返回文件路径与行数。',
    parameters: {
      'type': 'object',
      'properties': {
        'format': {
          'type': 'string',
          'enum': ['XLSX', 'ZIP'],
        },
        'range': {
          'type': 'string',
          'enum': ['ALL', 'ACTIVE'],
        },
        'include_thumbnail': {'type': 'boolean'},
        'include_note': {'type': 'boolean'},
      },
      'additionalProperties': false,
    },
  ),
];

/// 按工具名查找定义。
AgentToolDefinition? findAgentTool(String name) {
  for (final definition in agentToolDefinitions) {
    if (definition.name == name) {
      return definition;
    }
  }
  return null;
}

/// 按 JSON Schema 的常用子集校验参数，返回中文问题列表。
List<String> validateAgentToolArguments(
  AgentToolDefinition definition,
  Map<String, dynamic> arguments,
) {
  final errors = <String>[];
  _validateObject(arguments, definition.parameters, '', errors);
  return errors;
}

void _validateObject(
  Map<String, dynamic> value,
  Map<String, dynamic> schema,
  String path,
  List<String> errors,
) {
  final properties = schema['properties'];
  final required = schema['required'];
  if (required is List) {
    for (final key in required) {
      if (!value.containsKey(key)) {
        errors.add('${_label(path, '$key')}缺失');
      }
    }
  }
  if (properties is Map) {
    for (final entry in value.entries) {
      final propertySchema = properties[entry.key];
      if (propertySchema is Map) {
        _validateValue(
          entry.value,
          Map<String, dynamic>.from(propertySchema),
          _label(path, entry.key),
          errors,
        );
      } else if (schema['additionalProperties'] == false) {
        errors.add('未知参数：${_label(path, entry.key)}');
      }
    }
  }
}

void _validateValue(
  Object? value,
  Map<String, dynamic> schema,
  String path,
  List<String> errors,
) {
  final types = schema['type'];
  if (types != null && !_matchesType(value, types)) {
    errors.add('$path 类型不正确，应为 ${_typeLabel(types)}');
    return;
  }
  final enumValues = schema['enum'];
  if (enumValues is List && !enumValues.contains(value)) {
    errors.add('$path 的值 $value 不在允许范围：${enumValues.join('、')}');
  }
  if (schema['type'] == 'object' && value is Map) {
    _validateObject(Map<String, dynamic>.from(value), schema, path, errors);
  }
  if (schema['type'] == 'array' && value is List) {
    final items = schema['items'];
    if (items is Map) {
      for (var index = 0; index < value.length; index++) {
        _validateValue(
          value[index],
          Map<String, dynamic>.from(items),
          '$path[$index]',
          errors,
        );
      }
    }
  }
}

bool _matchesType(Object? value, Object types) {
  final allowed = types is List ? types : [types];
  return allowed.any(
    (type) => switch (type) {
      'string' => value is String,
      'number' => value is num,
      'integer' => value is int,
      'boolean' => value is bool,
      'array' => value is List,
      'object' => value is Map,
      'null' => value == null,
      _ => false,
    },
  );
}

String _typeLabel(Object types) {
  final allowed = types is List ? types : [types];
  return allowed.join(' 或 ');
}

String _label(String path, String name) {
  return path.isEmpty ? name : '$path.$name';
}
