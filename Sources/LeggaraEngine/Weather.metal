// Generated from Shaders/Weather.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace rain_vertex {
constant array<float2, int(6)> quadCorners_0 = { { float2(0.0f, 0.0f), float2(1.0f, 0.0f), float2(0.0f, 1.0f), float2(1.0f, 0.0f), float2(1.0f, 1.0f), float2(0.0f, 1.0f) } };
float3 hash31_0(uint n_0)
{
    uint3 _S1 = uint3(n_0, n_0 * 1664525U + 1013904223U, n_0 ^ 2654435769U) * uint3(1664525U)  + uint3(1013904223U) ;
    thread uint3 v_0 = _S1;
    v_0.x = v_0.x + _S1.y * _S1.z;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    uint3 _S2 = v_0 ^ (v_0 >> (uint3(16U) ));
    v_0 = _S2;
    v_0.x = v_0.x + _S2.y * _S2.z;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    return float3(v_0) * float3(2.32830643653869629e-10f) ;
}

float3 wrapPositive_0(float3 x_0, float m_0)
{
    float3 _S3 = float3(m_0) ;
    return x_0 - floor(x_0 / _S3) * _S3;
}

struct rain_vertex_Result_0
{
    float4 position_0 [[position]];
    float alpha_0 [[user(_SLANG_ATTR)]];
    float along_0 [[user(_SLANG_ATTR_1)]];
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct WeatherUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 rain_0;
    float4 light_0;
};

struct RainOut_0
{
    float4 position_1;
    float alpha_1;
    float along_1;
};

[[vertex]] rain_vertex_Result_0 rain_vertex(uint vid_0 [[vertex_id]], uint iid_0 [[instance_id]], uint base_instance_0 [[base_instance]], WeatherUniforms_natural_0 constant* u_0 [[buffer(0)]])
{
    float3 velocity_0 = float3(1.5f, -9.0f, 0.60000002384185791f);
    float R_0 = u_0->rain_0.y;
    float3 cam_0 = u_0->cameraPosition_0.xyz;
    float _S4 = 2.0f * R_0;
    float3 _S5 = float3(R_0) ;
    float3 rel_0 = wrapPositive_0(hash31_0(iid_0 - base_instance_0) * float3(_S4)  + velocity_0 * float3(u_0->cameraPosition_0.w)  - cam_0 + _S5, _S4) - _S5;
    float3 head_0 = cam_0 + rel_0;
    float3 tail_0 = head_0 - normalize(velocity_0) * float3(0.80000001192092896f) ;
    float _S6 = quadCorners_0[vid_0].x;
    thread RainOut_0 o_0;
    (&o_0)->position_1 = (((float4(mix(tail_0, head_0, float3(_S6) ) + normalize(cross(head_0 - tail_0, cam_0 - head_0)) * float3(0.012000000104308128f)  * float3((quadCorners_0[vid_0].y * 2.0f - 1.0f)) , 1.0f)) * (matrix<float,int(4),int(4)> (u_0->viewProjection_0.data_0[int(0)][int(0)], u_0->viewProjection_0.data_0[int(1)][int(0)], u_0->viewProjection_0.data_0[int(2)][int(0)], u_0->viewProjection_0.data_0[int(3)][int(0)], u_0->viewProjection_0.data_0[int(0)][int(1)], u_0->viewProjection_0.data_0[int(1)][int(1)], u_0->viewProjection_0.data_0[int(2)][int(1)], u_0->viewProjection_0.data_0[int(3)][int(1)], u_0->viewProjection_0.data_0[int(0)][int(2)], u_0->viewProjection_0.data_0[int(1)][int(2)], u_0->viewProjection_0.data_0[int(2)][int(2)], u_0->viewProjection_0.data_0[int(3)][int(2)], u_0->viewProjection_0.data_0[int(0)][int(3)], u_0->viewProjection_0.data_0[int(1)][int(3)], u_0->viewProjection_0.data_0[int(2)][int(3)], u_0->viewProjection_0.data_0[int(3)][int(3)]))));
    float _S7 = 1.0f - smoothstep(0.60000002384185791f * R_0, R_0, length(rel_0));
    float _S8 = head_0.y;
    bool _S9;
    if(_S8 > (u_0->rain_0.z))
    {
        _S9 = true;
    }
    else
    {
        _S9 = _S8 < (u_0->rain_0.w);
    }
    float fade_0;
    if(_S9)
    {
        fade_0 = 0.0f;
    }
    else
    {
        fade_0 = _S7;
    }
    (&o_0)->alpha_1 = fade_0 * 0.34999999403953552f * u_0->rain_0.x;
    (&o_0)->along_1 = _S6;
    RainOut_0 _S10 = o_0;
    thread rain_vertex_Result_0 _S11;
    (&_S11)->position_0 = _S10.position_1;
    (&_S11)->alpha_0 = _S10.alpha_1;
    (&_S11)->along_0 = _S10.along_1;
    return _S11;
}
} // namespace rain_vertex

namespace rain_fragment {
struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float alpha_0 [[user(_SLANG_ATTR)]];
    float along_0 [[user(_SLANG_ATTR_1)]];
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct WeatherUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 rain_0;
    float4 light_0;
};

[[fragment]] pixelOutput_0 rain_fragment(pixelInput_0 _S1 [[stage_in]], float4 position_0 [[position]], WeatherUniforms_natural_0 constant* u_0 [[buffer(0)]])
{
    float a_0 = _S1.alpha_0 * sin(_S1.along_0 * 3.1415927410125732f);
    pixelOutput_0 _S2 = { float4((u_0->light_0.xyz + float3(u_0->light_0.w) ) * float3(a_0) , a_0) };
    return _S2;
}
} // namespace rain_fragment

namespace bolt_vertex {
constant array<float2, int(6)> quadCorners_0 = { { float2(0.0f, 0.0f), float2(1.0f, 0.0f), float2(0.0f, 1.0f), float2(1.0f, 0.0f), float2(1.0f, 1.0f), float2(0.0f, 1.0f) } };
struct bolt_vertex_Result_0
{
    float4 position_0 [[position]];
    float across_0 [[user(_SLANG_ATTR)]];
    float brightness_0 [[user(_SLANG_ATTR_1)]];
};

struct BoltSegment_natural_0
{
    packed_float4 a_0;
    packed_float4 b_0;
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct WeatherUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 rain_0;
    float4 light_0;
};

struct KernelContext_0
{
    BoltSegment_natural_0 device* segments_0;
    WeatherUniforms_natural_0 constant* u_0;
};

struct BoltOut_0
{
    float4 position_1;
    float across_1;
    float brightness_1;
};

[[vertex]] bolt_vertex_Result_0 bolt_vertex(uint vid_0 [[vertex_id]], uint iid_0 [[instance_id]], uint base_instance_0 [[base_instance]], BoltSegment_natural_0 device* segments_1 [[buffer(1)]], WeatherUniforms_natural_0 constant* u_1 [[buffer(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->segments_0 = segments_1;
    (&kernelContext_0)->u_0 = u_1;
    BoltSegment_natural_0 s_0 = segments_1[iid_0 - base_instance_0];
    float4 _S1 = float4(s_0.b_0) ;
    float3 _S2 = _S1.xyz;
    float4 _S3 = float4(s_0.a_0) ;
    float3 _S4 = _S3.xyz;
    float _S5 = quadCorners_0[vid_0].y * 2.0f - 1.0f;
    thread BoltOut_0 o_0;
    (&o_0)->position_1 = (((float4(mix(_S4, _S2, float3(quadCorners_0[vid_0].x) ) + normalize(cross(_S2 - _S4, u_1->cameraPosition_0.xyz - _S4)) * float3(_S3.w)  * float3(3.0f)  * float3(_S5) , 1.0f)) * (matrix<float,int(4),int(4)> (u_1->viewProjection_0.data_0[int(0)][int(0)], u_1->viewProjection_0.data_0[int(1)][int(0)], u_1->viewProjection_0.data_0[int(2)][int(0)], u_1->viewProjection_0.data_0[int(3)][int(0)], u_1->viewProjection_0.data_0[int(0)][int(1)], u_1->viewProjection_0.data_0[int(1)][int(1)], u_1->viewProjection_0.data_0[int(2)][int(1)], u_1->viewProjection_0.data_0[int(3)][int(1)], u_1->viewProjection_0.data_0[int(0)][int(2)], u_1->viewProjection_0.data_0[int(1)][int(2)], u_1->viewProjection_0.data_0[int(2)][int(2)], u_1->viewProjection_0.data_0[int(3)][int(2)], u_1->viewProjection_0.data_0[int(0)][int(3)], u_1->viewProjection_0.data_0[int(1)][int(3)], u_1->viewProjection_0.data_0[int(2)][int(3)], u_1->viewProjection_0.data_0[int(3)][int(3)]))));
    (&o_0)->across_1 = _S5;
    (&o_0)->brightness_1 = _S1.w * min(u_1->light_0.w, 1.0f);
    thread bolt_vertex_Result_0 _S6;
    (&_S6)->position_0 = o_0.position_1;
    (&_S6)->across_0 = o_0.across_1;
    (&_S6)->brightness_0 = o_0.brightness_1;
    return _S6;
}
} // namespace bolt_vertex

namespace bolt_fragment {
struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float across_0 [[user(_SLANG_ATTR)]];
    float brightness_0 [[user(_SLANG_ATTR_1)]];
};

[[fragment]] pixelOutput_0 bolt_fragment(pixelInput_0 _S1 [[stage_in]], float4 position_0 [[position]])
{
    float x_0 = 1.0f - abs(_S1.across_0);
    pixelOutput_0 _S2 = { float4((float3((pow(x_0, 8.0f) * 1.5f))  + float3(0.55000001192092896f, 0.64999997615814209f, 1.0f) * float3((x_0 * x_0 * 0.34999999403953552f)) ) * float3(_S1.brightness_0)  * float3(12.0f) , 0.0f) };
    return _S2;
}
} // namespace bolt_fragment
