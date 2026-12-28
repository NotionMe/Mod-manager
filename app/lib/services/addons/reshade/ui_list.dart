/// The list of the shaders that draw the game's UI, and the settings it becomes.
///
/// ReShade itself draws its filters over the finished picture, the UI included.
/// REST, an add-on for ReShade, draws them right before the first shader of a list instead, so the UI stays as it is.
/// The list comes from UIFIX's page on GameBanana. Only its numbers are used, since the rest of it is for ten filters.
library;

import '../ini_lines.dart';

/// The settings of REST. It has the same name in UIFIX, where the list is in it.
const restSettings = 'ReshadeEffectShaderToggler.ini';

/// The shaders on the list, and the GameBanana file that they come from.
typedef UiList = ({int file, List<int> shaders});

/// The pixel shaders UIFIX marks as UI. Null when the file has another shape.
List<int>? uiShadersIn(String iniText) {
  final groups = iniValue(iniText, 'AmountGroups', section: 'General');
  if (groups != null && groups != '1') return null;
  int? number(String key) {
    final value = iniValue(iniText, key, section: _marked) ?? '';
    return _digits.hasMatch(value) ? int.tryParse(value) : null;
  }

  final amount = number('AmountHashes') ?? 0;
  final shaders = <int>[];
  while (shaders.length < amount) {
    final shader = number('ShaderHash${shaders.length}');
    if (shader == null || shader > 0xFFFFFFFF) return null;
    shaders.add(shader);
  }
  return shaders.isEmpty ? null : shaders;
}

const _marked = 'Group0_PixelShaders';
final _digits = RegExp(r'^\d+$');

/// REST's own settings file for [shaders], for every filter.
String restIni(List<int> shaders) => [
  '[General]',
  'ConfigVersion=1',
  'ResourceShim=none',
  'ConstantBufferHookType=default',
  'ConstantBufferHookCopyType=gpu_readback',
  'TrackDescriptors=True',
  'OverlayOpacity=0.200000',
  'ShaderCollectionFrames=10',
  'PreventRuntimeReload=False',
  'AmountGroups=1',
  '',
  '[Keybindings]',
  'PIXEL_SHADER_DOWN=97',
  'PIXEL_SHADER_UP=98',
  'PIXEL_SHADER_MARK=99',
  'PIXEL_SHADER_MARKED_DOWN=4449',
  'PIXEL_SHADER_MARKED_UP=4450',
  'VERTEX_SHADER_DOWN=100',
  'VERTEX_SHADER_UP=101',
  'VERTEX_SHADER_MARK=102',
  'VERTEX_SHADER_MARKED_DOWN=4452',
  'VERTEX_SHADER_MARKED_UP=4453',
  'INVOCATION_DOWN=103',
  'INVOCATION_UP=104',
  'DESCRIPTOR_DOWN=109',
  'DESCRIPTOR_UP=107',
  '',
  '[Group0_VertexShaders]',
  'AmountHashes=0',
  '',
  '[$_marked]',
  for (final (i, shader) in shaders.indexed) 'ShaderHash$i=$shader',
  'AmountHashes=${shaders.length}',
  '',
  '[Group0_ComputeShaders]',
  'AmountHashes=0',
  '',
  '[Group0_Constants]',
  'AmountConstants=0',
  '',
  '[Group0]',
  'Name=A - UIFIX list',
  'ToggleKey=0',
  'Active=True',
  'RenderToSRVs=False',
  'RenderSRVPipelineSlot=1',
  'RenderSRVDescriptorIndex=0',
  'RenderSRVShaderStage=0',
  'RenderTargetIndex=0',
  'InvocationLocation=0',
  'MatchSwapchainResolutionOnly=0',
  'RequeueAfterRTMatchingFailure=False',
  'AllowAllTechniques=True',
  'TechniqueExceptions=False',
  'ProvideTextureBinding=False',
  'ClearTextureBindings=False',
  'CopyTextureBinding=False',
  'FlipBufferBinding=False',
  'ExtractConstants=False',
  'ConstantPipelineSlot=2',
  'ConstantDescriptorIndex=0',
  'ConstantPushMode=False',
  'ConstantShaderStage=0',
  'ExtractSRVs=False',
  'SRVPipelineSlot=1',
  'SRVDescriptorIndex=0',
  'SRVShaderStage=0',
  'BindingRenderTargetIndex=0',
  'BindingInvocationLocation=0',
  'BindingMatchSwapchainResolutionOnly=0',
  'ClearPreviewAlpha=True',
  'TonemapHDRtoSDRtoHDR=False',
  'PreserveTargetAlphaChannel=False',
  'FlipBuffer=False',
  'AutoRenderSRV=True',
  'HideMarkedShaders=False',
  '',
].join('\r\n');
