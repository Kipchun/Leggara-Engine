// Generated from Shaders/Vegetation.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace grass_generate {
float4 hash4_0(int2 c_0, uint seed_0)
{
    uint4 _S1 = uint4((as_type<uint2>((c_0))), seed_0, seed_0 ^ 2654435769U) * uint4(1664525U)  + uint4(1013904223U) ;
    thread uint4 v_0 = _S1;
    v_0.x = v_0.x + _S1.y * _S1.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    uint4 _S2 = v_0 ^ (v_0 >> (uint4(16U) ));
    v_0 = _S2;
    v_0.x = v_0.x + _S2.y * _S2.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    return float4(v_0) * float4(2.32830643653869629e-10f) ;
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float groundHeight_0(float2 xz_0, float halfSize_0, float cell_0, texture2d<float, access::sample> hm_0)
{
    float2 g_0 = clamp((xz_0 + float2(halfSize_0) ) / float2(cell_0) , float2(0.0f) , float2((float(textureSize_0(hm_0).x - 1U) - 0.0010000000474974513f)) );
    float2 _S3 = floor(g_0);
    uint2 _S4 = uint2(_S3);
    float2 f_0 = g_0 - _S3;
    int3 _S5 = int3(uint3(_S4, 0U));
    int3 _S6 = int3(uint3(_S4 + uint2(1U, 0U), 0U));
    int3 _S7 = int3(uint3(_S4 + uint2(0U, 1U), 0U));
    int3 _S8 = int3(uint3(_S4 + uint2(1U, 1U), 0U));
    float _S9 = f_0.x;
    return mix(mix(((hm_0).read(vec<uint,2>(((_S5)).xy), uint(((_S5)).z))).x, ((hm_0).read(vec<uint,2>(((_S6)).xy), uint(((_S6)).z))).x, _S9), mix(((hm_0).read(vec<uint,2>(((_S7)).xy), uint(((_S7)).z))).x, ((hm_0).read(vec<uint,2>(((_S8)).xy), uint(((_S8)).z))).x, _S9), f_0.y);
}

float3 groundNormal_0(float2 xz_1, float halfSize_1, float cell_1, texture2d<float, access::sample> hm_1)
{
    float2 _S10 = float2(cell_1, 0.0f);
    float2 _S11 = float2(0.0f, cell_1);
    return normalize(float3(groundHeight_0(xz_1 - _S10, halfSize_1, cell_1, hm_1) - groundHeight_0(xz_1 + _S10, halfSize_1, cell_1, hm_1), 2.0f * cell_1, groundHeight_0(xz_1 - _S11, halfSize_1, cell_1, hm_1) - groundHeight_0(xz_1 + _S11, halfSize_1, cell_1, hm_1)));
}

bool outsideView_0(float3 p_0, matrix<float,int(4),int(4)>  vp_0, float margin_0)
{
    float4 c_1 = (((float4(p_0, 1.0f)) * (vp_0)));
    float _S12 = c_1.w;
    bool _S13;
    if(_S12 <= 0.0f)
    {
        _S13 = true;
    }
    else
    {
        _S13 = (abs(c_1.x)) > (_S12 * margin_0);
    }
    if(_S13)
    {
        _S13 = true;
    }
    else
    {
        _S13 = (abs(c_1.y)) > (_S12 * margin_0);
    }
    return _S13;
}

uint atomicAdd_0(uint device* buffer_0, uint index_0, uint value_0)
{
    uint old_0 = atomic_fetch_add_explicit(((atomic_uint device*)(buffer_0+index_0)), value_0, memory_order_relaxed);
    return old_0;
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct GrassBlade_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct KernelContext_0
{
    float4 constant* layer_0;
    VegetationUniforms_natural_0 constant* u_0;
    texture2d<float, access::sample> heightMap_0;
    texture3d<float, access::sample> noise_0;
    sampler linearRepeat_0;
    uint device* grassArgs_0;
    uint constant* maxBlades_0;
    GrassBlade_natural_0 device* blades_0;
};

[[kernel]] void grass_generate(uint3 gid_0 [[thread_position_in_grid]], float4 constant* layer_1 [[buffer(1)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], texture2d<float, access::sample> heightMap_1 [[texture(0)]], texture3d<float, access::sample> noise_1 [[texture(1)]], sampler linearRepeat_1 [[sampler(1)]], uint device* grassArgs_1 [[buffer(3)]], uint constant* maxBlades_1 [[buffer(4)]], GrassBlade_natural_0 device* blades_1 [[buffer(2)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->layer_0 = layer_1;
    (&kernelContext_0)->u_0 = u_1;
    (&kernelContext_0)->heightMap_0 = heightMap_1;
    (&kernelContext_0)->noise_0 = noise_1;
    (&kernelContext_0)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_0)->grassArgs_0 = grassArgs_1;
    (&kernelContext_0)->maxBlades_0 = maxBlades_1;
    (&kernelContext_0)->blades_0 = blades_1;
    uint2 gid_1 = gid_0.xy;
    float4 _S14 = *layer_1;
    uint n_0 = uint((*layer_1).y);
    bool _S15;
    if((gid_1.x) >= n_0)
    {
        _S15 = true;
    }
    else
    {
        _S15 = (gid_1.y) >= n_0;
    }
    if(_S15)
    {
        return;
    }
    float cellSize_0 = _S14.x;
    float2 _S16 = (&kernelContext_0)->u_0->cameraPosition_0.xyz.xz;
    float2 _S17 = float2(cellSize_0) ;
    int2 wc_0 = int2(floor(_S16 / _S17)) + int2(gid_1) - int2(uint2((n_0 / 2U)) );
    float4 r_0 = hash4_0(wc_0, uint(cellSize_0 * 1000.0f));
    float2 xz_2 = (float2(wc_0) + r_0.xy) * _S17;
    float d_0 = distance(xz_2, _S16);
    float halfSize_2 = (&kernelContext_0)->u_0->terrain_0.x;
    float cell_2 = (&kernelContext_0)->u_0->terrain_0.y;
    if(d_0 < (_S14.z))
    {
        _S15 = true;
    }
    else
    {
        _S15 = d_0 > (_S14.w);
    }
    if(_S15)
    {
        _S15 = true;
    }
    else
    {
        _S15 = any((abs(xz_2)) > (float2((halfSize_2 - 2.0f)) ));
    }
    if(_S15)
    {
        return;
    }
    float h_1 = groundHeight_0(xz_2, halfSize_2, cell_2, (&kernelContext_0)->heightMap_0);
    float water_0 = (&kernelContext_0)->u_0->sunDirection_0.w;
    float density_0 = (1.0f - smoothstep(0.15999999642372131f, 0.30000001192092896f, 1.0f - groundNormal_0(xz_2, halfSize_2, cell_2, (&kernelContext_0)->heightMap_0).y)) * (1.0f - smoothstep(125.0f, 150.0f, h_1)) * smoothstep(water_0 + 3.5f, water_0 + 6.0f, h_1) * (0.34999999403953552f + 0.64999997615814209f * smoothstep(0.60000002384185791f, 0.85000002384185791f, (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(40.0f) , 0.27000001072883606f)), level((0.0f)))).x));
    if((r_0.z) > density_0)
    {
        return;
    }
    float3 root_0 = float3(xz_2.x, h_1, xz_2.y);
    if(outsideView_0(root_0 + float3(0.0f, 0.40000000596046448f, 0.0f), matrix<float,int(4),int(4)> ((&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(3)]), 1.1499999761581421f))
    {
        return;
    }
    float _S18 = _S14.w;
    float height_0 = mix(0.30000001192092896f, 0.80000001192092896f, r_0.w) * (0.60000002384185791f + 0.40000000596046448f * density_0) * (1.0f - smoothstep(_S18 * 0.69999998807907104f, _S18, d_0));
    if(height_0 < 0.029999999329447746f)
    {
        return;
    }
    uint index_1 = atomicAdd_0((&kernelContext_0)->grassArgs_0, 1U, 1U);
    if(index_1 >= (*(&kernelContext_0)->maxBlades_0))
    {
        return;
    }
    float4 r2_0 = hash4_0(wc_0, 77U);
    float variation_0 = saturate(mix(r2_0.y, smoothstep(0.30000001192092896f, 0.80000001192092896f, (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(14.0f) , 0.61000001430511475f)), level((0.0f)))).y), 0.60000002384185791f));
    ((&kernelContext_0)->blades_0+index_1)->base_0 = packed_float4(float4(root_0, height_0)) ;
    ((&kernelContext_0)->blades_0+index_1)->shape_0 = packed_float4(float4(r2_0.x * 2.0f * 3.1415927410125732f, cellSize_0 * 0.34999999403953552f, variation_0, r2_0.z * 6.2800002098083496f)) ;
    return;
}
} // namespace grass_generate

namespace grass_vertex {
struct grass_vertex_Result_0
{
    float4 position_0 [[position]];
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float t_0 [[user(_SLANG_ATTR_2)]];
    float variation_0 [[user(_SLANG_ATTR_3)]];
};

struct GrassBlade_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct GrassOut_0
{
    float4 position_1;
    float3 worldPos_1;
    float3 normal_1;
    float t_1;
    float variation_1;
};

struct KernelContext_0
{
    uint constant* maxBladesDrawn_0;
    GrassBlade_natural_0 device* bladesIn_0;
    VegetationUniforms_natural_0 constant* u_0;
    texture3d<float, access::sample> vertexNoise_0;
    sampler linearRepeat_0;
};

[[vertex]] grass_vertex_Result_0 grass_vertex(uint vid_0 [[vertex_id]], uint iid_0 [[instance_id]], uint base_instance_0 [[base_instance]], uint constant* maxBladesDrawn_1 [[buffer(2)]], GrassBlade_natural_0 device* bladesIn_1 [[buffer(1)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], texture3d<float, access::sample> vertexNoise_1 [[texture(0)]], sampler linearRepeat_1 [[sampler(1)]])
{
    GrassOut_0 _S1;
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->maxBladesDrawn_0 = maxBladesDrawn_1;
    (&kernelContext_0)->bladesIn_0 = bladesIn_1;
    (&kernelContext_0)->u_0 = u_1;
    (&kernelContext_0)->vertexNoise_0 = vertexNoise_1;
    (&kernelContext_0)->linearRepeat_0 = linearRepeat_1;
    uint _S2 = iid_0 - base_instance_0;
    for(;;)
    {
        thread GrassOut_0 o_0;
        if(_S2 >= (*(&kernelContext_0)->maxBladesDrawn_0))
        {
            (&o_0)->position_1 = float4(2.0f, 2.0f, 2.0f, 1.0f);
            _S1 = o_0;
            break;
        }
        GrassBlade_natural_0 b_0 = (&kernelContext_0)->bladesIn_0[_S2];
        bool _S3 = vid_0 == 6U;
        float t_2;
        if(_S3)
        {
            t_2 = 1.0f;
        }
        else
        {
            t_2 = float(vid_0 / 2U) / 3.0f;
        }
        float side_0;
        if(_S3)
        {
            side_0 = 0.0f;
        }
        else
        {
            if((vid_0 & 1U) != 0U)
            {
                side_0 = 1.0f;
            }
            else
            {
                side_0 = -1.0f;
            }
        }
        float4 _S4 = float4(b_0.shape_0) ;
        float a_0 = _S4.x;
        float _S5 = cos(a_0);
        float _S6 = sin(a_0);
        float3 forward_0 = float3(- _S6, 0.0f, _S5);
        float4 _S7 = float4(b_0.base_0) ;
        float time_0 = (&kernelContext_0)->u_0->cameraPosition_0.w;
        float2 windDir_0 = (&kernelContext_0)->u_0->wind_0.xy;
        float2 _S8 = _S7.xz;
        float bend_0 = (0.15000000596046448f + ((0.5f + 0.5f * sin(time_0 * 1.7999999523162842f + _S4.w + dot(_S8, windDir_0) * 0.34999999403953552f)) * 0.30000001192092896f + saturate(((((&kernelContext_0)->vertexNoise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3((_S8 - windDir_0 * float2(time_0)  * float2(4.0f) ) / float2(25.0f) , 0.5f)), level((0.0f)))).x - 0.60000002384185791f) * 3.0f)) * (&kernelContext_0)->u_0->wind_0.z) * t_2 * t_2;
        float3 _S9 = float3(_S7.w) ;
        float3 _S10 = float3(_S5, 0.0f, _S6) * float3(side_0) ;
        float3 _S11 = float3(windDir_0.x, 0.0f, windDir_0.y) * float3(bend_0) ;
        float3 p_0 = _S7.xyz + float3(0.0f, 1.0f, 0.0f) * float3(t_2)  * _S9 * float3((1.0f - 0.30000001192092896f * bend_0))  + _S10 * float3(_S4.y)  * float3((1.0f - 0.85000002384185791f * t_2))  + (_S11 * _S9 + forward_0 * float3(0.20000000298023224f)  * _S9 * float3(t_2)  * float3(t_2) );
        (&o_0)->position_1 = (((float4(p_0, 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(3)]))));
        (&o_0)->worldPos_1 = p_0;
        (&o_0)->normal_1 = normalize(forward_0 + float3(0.0f, 0.60000002384185791f, 0.0f) + _S11 + _S10 * float3(0.5f) );
        (&o_0)->t_1 = t_2;
        (&o_0)->variation_1 = _S4.z;
        _S1 = o_0;
        break;
    }
    thread grass_vertex_Result_0 _S12;
    (&_S12)->position_0 = _S1.position_1;
    (&_S12)->worldPos_0 = _S1.worldPos_1;
    (&_S12)->normal_0 = _S1.normal_1;
    (&_S12)->t_0 = _S1.t_1;
    (&_S12)->variation_0 = _S1.variation_1;
    return _S12;
}
} // namespace grass_vertex

namespace grass_fragment {
float3 srgbToLinear_0(float3 c_0)
{
    return pow(c_0, float3(2.2000000476837158f) );
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0
{
    array<_MatrixStorage_float4x4_ColMajornatural_0, int(3)> data_1;
};

struct ShadowUniforms_natural_0
{
    _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0 cascades_0;
    float4 splits_0;
    float4 texel_0;
};

struct KernelContext_0
{
    VegetationUniforms_natural_0 constant* u_0;
    ShadowUniforms_natural_0 constant* shadows_0;
    sampler linearClamp_0;
    sampler shadowCompareSampler_0;
    sampler skySampler_0;
    texture2d<float, access::sample> cloudShadow_0;
    texture2d<float, access::sample> skyView_0;
    texture2d<float, access::sample> terrainLighting_0;
    texture2d_array<float, access::sample> shadowMap_0;
};

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_0)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_0->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float t_1 [[user(_SLANG_ATTR_2)]];
    float variation_0 [[user(_SLANG_ATTR_3)]];
};

float objectShadow_0(float3 _S1, float3 _S2, float _S3, texture2d_array<float, access::sample> _S4, KernelContext_0 thread* kernelContext_1)
{
    float4 _S5 = kernelContext_1->shadows_0->splits_0;
    uint c_1;
    if(_S3 < (kernelContext_1->shadows_0->splits_0.x))
    {
        c_1 = 0U;
    }
    else
    {
        if(_S3 < (_S5.y))
        {
            c_1 = 1U;
        }
        else
        {
            c_1 = 2U;
        }
    }
    float _S6 = _S5.z;
    if(_S3 > _S6)
    {
        return 1.0f;
    }
    float4 lp_0 = (((float4(_S1 + _S2 * float3(kernelContext_1->shadows_0->texel_0[c_1])  * float3(1.5f) , 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(3)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(3)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(3)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(3)]))));
    float2 uv_0 = float2(lp_0.x * 0.5f + 0.5f, 0.5f - lp_0.y * 0.5f);
    float z_0 = lp_0.z - 0.00039999998989515007f;
    thread uint mapW_0;
    thread uint mapH_0;
    thread uint mapLayers_0;
    (*((&mapW_0)) = (_S4).get_width(0)),(*((&mapH_0)) = (_S4).get_height(0)),(*((&mapLayers_0)) = (_S4).get_array_size());
    float2 ts_0 = float2(0.5f)  / float2(float(mapW_0), float(mapH_0));
    float _S7 = ts_0.x;
    float _S8 = - _S7;
    float _S9 = ts_0.y;
    float _S10 = - _S9;
    float _S11 = float(c_1);
    float3 _S12 = float3(uv_0 + float2(_S8, _S10), _S11);
    depth2d_array<float, access::sample> _S13;
    {
        auto _slang_ordinary_texture = _S4;
        _S13 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S14 = ((_S13).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S12)).xy, uint(((_S12)).z), (z_0), level((0.0f))));
    float3 _S15 = float3(uv_0 + float2(_S7, _S10), _S11);
    depth2d_array<float, access::sample> _S16;
    {
        auto _slang_ordinary_texture = _S4;
        _S16 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S17 = ((_S16).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S15)).xy, uint(((_S15)).z), (z_0), level((0.0f))));
    float _S18 = _S14 + _S17;
    float3 _S19 = float3(uv_0 + float2(_S8, _S9), _S11);
    depth2d_array<float, access::sample> _S20;
    {
        auto _slang_ordinary_texture = _S4;
        _S20 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S21 = ((_S20).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S19)).xy, uint(((_S19)).z), (z_0), level((0.0f))));
    float _S22 = _S18 + _S21;
    float3 _S23 = float3(uv_0 + float2(_S7, _S9), _S11);
    depth2d_array<float, access::sample> _S24;
    {
        auto _slang_ordinary_texture = _S4;
        _S24 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S25 = ((_S24).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S23)).xy, uint(((_S23)).z), (z_0), level((0.0f))));
    return mix(0.25f * (_S22 + _S25), 1.0f, smoothstep(_S6 * 0.80000001192092896f, _S6, _S3));
}

float3 shadeVegetation_0(float3 _S26, float3 _S27, float3 _S28, float _S29, float _S30, float _S31, float _S32, float _S33, texture2d<float, access::sample> _S34, texture2d<float, access::sample> _S35, texture2d<float, access::sample> _S36, texture2d_array<float, access::sample> _S37, KernelContext_0 thread* kernelContext_2)
{
    float3 L_0 = normalize(kernelContext_2->u_0->sunDirection_0.xyz);
    float3 toCamera_0 = kernelContext_2->u_0->cameraPosition_0.xyz - _S26;
    float dist_0 = length(toCamera_0);
    float3 V_0 = toCamera_0 / float3(dist_0) ;
    float2 _S38 = _S26.xz;
    float _S39 = _S26.y;
    float4 _S40 = kernelContext_2->u_0->terrain_0;
    float2 _S41 = float2(0.5f) ;
    float4 _S42 = kernelContext_2->u_0->sunColor_0;
    float _S43 = kernelContext_2->u_0->sunColor_0.w;
    float4 tl_0 = ((_S36).sample((kernelContext_2->linearClamp_0), (((_S38 + float2(kernelContext_2->u_0->terrain_0.x) ) / float2(kernelContext_2->u_0->terrain_0.y)  + _S41) / float2(float(textureSize_0(_S36).x)) ), level((0.0f))));
    float sun_0 = ((_S34).sample((kernelContext_2->linearClamp_0), ((_S38 - L_0.xz * float2((_S39 / L_0.y)) ) / float2((2.0f * kernelContext_2->u_0->terrain_0.z))  + _S41), level((0.0f)))).x * _S43 * saturate((_S39 - tl_0.x) / (1.0f + tl_0.y * 0.029999999329447746f) + 0.5f);
    float _S44 = objectShadow_0(_S26, _S27, dist_0, _S37, kernelContext_2);
    float sun_1 = sun_0 * mix(_S44, 1.0f, _S33);
    float ao_0 = tl_0.z * _S29;
    float _S45 = dot(_S27, L_0);
    float NdotL_0 = saturate((_S45 + _S31) / (1.0f + _S31));
    float highlight_0 = _S32 * pow(saturate(dot(_S27, normalize(L_0 + V_0))), 24.0f) * NdotL_0;
    float backlight_0 = _S30 * pow(saturate(dot(- V_0, L_0)), 3.0f);
    float through_0 = _S30 * 0.5f * saturate(- _S45);
    float3 _S46 = sampleSky_0(float3(0.0f, 1.0f, 0.0f), L_0, _S35, kernelContext_2);
    float3 _S47 = _S42.xyz;
    float3 _S48 = float3(3.1415927410125732f) ;
    float3 color_0 = _S28 / _S48 * (_S47 * float3((sun_1 * (NdotL_0 + backlight_0 + through_0) + _S30 * (0.059999998658895493f + 0.10000000149011612f * sun_1) * _S43))  + _S46 * _S48 * float3(ao_0)  * float3(_S40.w) ) + _S47 * float3(sun_1)  * float3(highlight_0) ;
    float3 _S49 = sampleSky_0(normalize(float3(- V_0.x, max(- V_0.y, 0.029999999329447746f), - V_0.z)), L_0, _S35, kernelContext_2);
    return mix(color_0, _S49, float3((1.0f - exp(- dist_0 * kernelContext_2->u_0->wind_0.w))) );
}

[[fragment]] pixelOutput_0 grass_fragment(pixelInput_0 _S50 [[stage_in]], bool frontFacing_0 [[front_facing]], float4 position_0 [[position]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], ShadowUniforms_natural_0 constant* shadows_1 [[buffer(1)]], sampler linearClamp_1 [[sampler(0)]], sampler shadowCompareSampler_1 [[sampler(3)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> cloudShadow_1 [[texture(0)]], texture2d<float, access::sample> skyView_2 [[texture(1)]], texture2d<float, access::sample> terrainLighting_1 [[texture(2)]], texture2d_array<float, access::sample> shadowMap_1 [[texture(4)]])
{
    thread KernelContext_0 kernelContext_3;
    (&kernelContext_3)->u_0 = u_1;
    (&kernelContext_3)->shadows_0 = shadows_1;
    (&kernelContext_3)->linearClamp_0 = linearClamp_1;
    (&kernelContext_3)->shadowCompareSampler_0 = shadowCompareSampler_1;
    (&kernelContext_3)->skySampler_0 = skySampler_1;
    (&kernelContext_3)->cloudShadow_0 = cloudShadow_1;
    (&kernelContext_3)->skyView_0 = skyView_2;
    (&kernelContext_3)->terrainLighting_0 = terrainLighting_1;
    (&kernelContext_3)->shadowMap_0 = shadowMap_1;
    thread float3 n_0 = normalize(_S50.normal_0);
    if(!frontFacing_0)
    {
        n_0.xz = - n_0.xz;
    }
    float3 _S51 = shadeVegetation_0(_S50.worldPos_0, n_0, srgbToLinear_0(mix(mix(float3(0.17000000178813934f, 0.23999999463558197f, 0.079999998211860657f), float3(0.23999999463558197f, 0.28999999165534973f, 0.10999999940395355f), float3(_S50.variation_0) ), mix(mix(float3(0.31999999284744263f, 0.41999998688697815f, 0.17000000178813934f), float3(0.43999999761581421f, 0.44999998807907104f, 0.23000000417232513f), float3((_S50.variation_0 * _S50.variation_0 * _S50.variation_0)) ), float3(0.51999998092651367f, 0.47999998927116394f, 0.2800000011920929f), float3((smoothstep(0.75f, 1.0f, _S50.variation_0) * smoothstep(0.5f, 1.0f, _S50.t_1))) ), float3(_S50.t_1) )), mix(0.34999999403953552f, 1.0f, _S50.t_1), 0.60000002384185791f, 0.0f, 0.11999999731779099f, 0.0f, (&kernelContext_3)->cloudShadow_0, (&kernelContext_3)->skyView_0, (&kernelContext_3)->terrainLighting_0, (&kernelContext_3)->shadowMap_0, &kernelContext_3);
    pixelOutput_0 _S52 = { float4(_S51, 1.0f) };
    return _S52;
}
} // namespace grass_fragment

namespace trees_generate {
float4 hash4_0(int2 c_0, uint seed_0)
{
    uint4 _S1 = uint4((as_type<uint2>((c_0))), seed_0, seed_0 ^ 2654435769U) * uint4(1664525U)  + uint4(1013904223U) ;
    thread uint4 v_0 = _S1;
    v_0.x = v_0.x + _S1.y * _S1.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    uint4 _S2 = v_0 ^ (v_0 >> (uint4(16U) ));
    v_0 = _S2;
    v_0.x = v_0.x + _S2.y * _S2.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    return float4(v_0) * float4(2.32830643653869629e-10f) ;
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float groundHeight_0(float2 xz_0, float halfSize_0, float cell_0, texture2d<float, access::sample> hm_0)
{
    float2 g_0 = clamp((xz_0 + float2(halfSize_0) ) / float2(cell_0) , float2(0.0f) , float2((float(textureSize_0(hm_0).x - 1U) - 0.0010000000474974513f)) );
    float2 _S3 = floor(g_0);
    uint2 _S4 = uint2(_S3);
    float2 f_0 = g_0 - _S3;
    int3 _S5 = int3(uint3(_S4, 0U));
    int3 _S6 = int3(uint3(_S4 + uint2(1U, 0U), 0U));
    int3 _S7 = int3(uint3(_S4 + uint2(0U, 1U), 0U));
    int3 _S8 = int3(uint3(_S4 + uint2(1U, 1U), 0U));
    float _S9 = f_0.x;
    return mix(mix(((hm_0).read(vec<uint,2>(((_S5)).xy), uint(((_S5)).z))).x, ((hm_0).read(vec<uint,2>(((_S6)).xy), uint(((_S6)).z))).x, _S9), mix(((hm_0).read(vec<uint,2>(((_S7)).xy), uint(((_S7)).z))).x, ((hm_0).read(vec<uint,2>(((_S8)).xy), uint(((_S8)).z))).x, _S9), f_0.y);
}

float3 groundNormal_0(float2 xz_1, float halfSize_1, float cell_1, texture2d<float, access::sample> hm_1)
{
    float2 _S10 = float2(cell_1, 0.0f);
    float2 _S11 = float2(0.0f, cell_1);
    return normalize(float3(groundHeight_0(xz_1 - _S10, halfSize_1, cell_1, hm_1) - groundHeight_0(xz_1 + _S10, halfSize_1, cell_1, hm_1), 2.0f * cell_1, groundHeight_0(xz_1 - _S11, halfSize_1, cell_1, hm_1) - groundHeight_0(xz_1 + _S11, halfSize_1, cell_1, hm_1)));
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct Tree_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct KernelContext_0
{
    VegetationUniforms_natural_0 constant* u_0;
    texture2d<float, access::sample> heightMap_0;
    sampler linearRepeat_0;
    texture3d<float, access::sample> noise_0;
    uint constant* typeCount_0;
    uint device* treeArgs_0;
    uint constant* maxTrees_0;
    Tree_natural_0 device* trees_0;
};

float forestDensity_0(float h_1, float slope_0, float water_0, float2 xz_2, texture3d<float, access::sample> noise_1, KernelContext_0 thread* kernelContext_0)
{
    return smoothstep(35.0f, 60.0f, h_1) * (1.0f - smoothstep(100.0f, 125.0f, h_1)) * (1.0f - smoothstep(0.11999999731779099f, 0.25f, slope_0)) * smoothstep(water_0 + 5.0f, water_0 + 9.0f, h_1) * smoothstep(0.34999999403953552f, 0.55000001192092896f, saturate((((noise_1).sample((kernelContext_0->linearRepeat_0), (float3(xz_2 / float2(180.0f) , 0.82999998331069946f)), level((0.0f)))).x - 0.62000000476837158f) / 0.33000001311302185f));
}

uint atomicAdd_0(uint device* buffer_0, uint index_0, uint value_0)
{
    uint old_0 = atomic_fetch_add_explicit(((atomic_uint device*)(buffer_0+index_0)), value_0, memory_order_relaxed);
    return old_0;
}

[[kernel]] void trees_generate(uint3 gid_0 [[thread_position_in_grid]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], texture2d<float, access::sample> heightMap_1 [[texture(0)]], sampler linearRepeat_1 [[sampler(1)]], texture3d<float, access::sample> noise_2 [[texture(1)]], uint constant* typeCount_1 [[buffer(4)]], uint device* treeArgs_1 [[buffer(2)]], uint constant* maxTrees_1 [[buffer(3)]], Tree_natural_0 device* trees_1 [[buffer(1)]])
{
    thread KernelContext_0 kernelContext_1;
    (&kernelContext_1)->u_0 = u_1;
    (&kernelContext_1)->heightMap_0 = heightMap_1;
    (&kernelContext_1)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_1)->noise_0 = noise_2;
    (&kernelContext_1)->typeCount_0 = typeCount_1;
    (&kernelContext_1)->treeArgs_0 = treeArgs_1;
    (&kernelContext_1)->maxTrees_0 = maxTrees_1;
    (&kernelContext_1)->trees_0 = trees_1;
    uint2 gid_1 = gid_0.xy;
    float halfSize_2 = u_1->terrain_0.x;
    float cell_2 = u_1->terrain_0.y;
    uint n_0 = uint(2.0f * halfSize_2 / 4.5f);
    bool _S12;
    if((gid_1.x) >= n_0)
    {
        _S12 = true;
    }
    else
    {
        _S12 = (gid_1.y) >= n_0;
    }
    if(_S12)
    {
        return;
    }
    int2 _S13 = int2(gid_1);
    float4 r_0 = hash4_0(_S13, 991U);
    float2 xz_3 = (float2(gid_1) + float2(0.15000000596046448f)  + r_0.xy * float2(0.69999998807907104f) ) * float2(4.5f)  - float2(halfSize_2) ;
    float h_2 = groundHeight_0(xz_3, halfSize_2, cell_2, (&kernelContext_1)->heightMap_0);
    float slope_1 = 1.0f - groundNormal_0(xz_3, halfSize_2, cell_2, (&kernelContext_1)->heightMap_0).y;
    float water_1 = (&kernelContext_1)->u_0->sunDirection_0.w;
    float _S14 = forestDensity_0(h_2, slope_1, water_1, xz_3, (&kernelContext_1)->noise_0, &kernelContext_1);
    if((r_0.z) > (_S14 * 0.85000002384185791f + 0.012000000104308128f * (1.0f - smoothstep(0.10000000149011612f, 0.20000000298023224f, slope_1)) * smoothstep(water_1 + 5.0f, water_1 + 9.0f, h_2) * (1.0f - smoothstep(110.0f, 130.0f, h_2))))
    {
        return;
    }
    float4 r2_0 = hash4_0(_S13, 1337U);
    uint _S15 = *(&kernelContext_1)->typeCount_0;
    uint _S16 = min(uint(r2_0.w * float(*(&kernelContext_1)->typeCount_0)), *(&kernelContext_1)->typeCount_0 - 1U);
    uint index_1 = atomicAdd_0((&kernelContext_1)->treeArgs_0, _S16 * 5U + 1U, 1U);
    uint _S17 = *(&kernelContext_1)->maxTrees_0;
    if(index_1 >= (*(&kernelContext_1)->maxTrees_0))
    {
        return;
    }
    uint index_2 = index_1 + _S16 * _S17;
    bool _S18 = _S15 > 1U;
    float2 sizeRange_0;
    if(_S18)
    {
        sizeRange_0 = float2(0.85000002384185791f, 1.3500000238418579f);
    }
    else
    {
        sizeRange_0 = float2(0.69999998807907104f, 1.3500000238418579f);
    }
    Tree_natural_0 device* _S19 = (&kernelContext_1)->trees_0+index_2;
    float _S20 = xz_3.x;
    float _S21;
    if(_S18)
    {
        _S21 = 0.15000000596046448f;
    }
    else
    {
        _S21 = 0.30000001192092896f;
    }
    _S19->base_0 = packed_float4(float4(_S20, h_2 - _S21, xz_3.y, mix(sizeRange_0.x, sizeRange_0.y, r_0.w))) ;
    ((&kernelContext_1)->trees_0+index_2)->shape_0 = packed_float4(float4(r2_0.x * 6.2800002098083496f, r2_0.y, r2_0.z * 6.2800002098083496f, 0.0f)) ;
    return;
}
} // namespace trees_generate

namespace trees_cull {
bool sphereInView_0(float3 center_0, float radius_0, matrix<float,int(4),int(4)>  m_0)
{
    array<float4, int(6)> _S1 = { { m_0[int(3)] + m_0[int(0)], m_0[int(3)] - m_0[int(0)], m_0[int(3)] + m_0[int(1)], m_0[int(3)] - m_0[int(1)], m_0[int(2)], m_0[int(3)] - m_0[int(2)] } };
    uint k_0 = 0U;
    for(;;)
    {
        if(k_0 < 6U)
        {
        }
        else
        {
            break;
        }
        float3 _S2 = _S1[k_0].xyz;
        if((dot(_S2, center_0) + _S1[k_0].w) < (- radius_0 * length(_S2)))
        {
            return false;
        }
        k_0 = k_0 + 1U;
    }
    return true;
}

uint atomicAdd_0(uint device* buffer_0, uint index_0, uint value_0)
{
    uint old_0 = atomic_fetch_add_explicit(((atomic_uint device*)(buffer_0+index_0)), value_0, memory_order_relaxed);
    return old_0;
}

struct Tree_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct _Array_natural_matrixx3Cfloatx2C4x2C4x3E4_0
{
    array<_MatrixStorage_float4x4_ColMajornatural_0, int(4)> data_1;
};

struct CullViews_natural_0
{
    _Array_natural_matrixx3Cfloatx2C4x2C4x3E4_0 m_1;
};

struct KernelContext_0
{
    uint4 constant* info_0;
    uint device* placed_0;
    Tree_natural_0 device* placedTrees_0;
    CullViews_natural_0 constant* views_0;
    uint device* treeArgs_0;
    Tree_natural_0 device* culled_0;
};

[[kernel]] void trees_cull(uint3 gid_0 [[thread_position_in_grid]], uint4 constant* info_1 [[buffer(4)]], uint device* placed_1 [[buffer(5)]], Tree_natural_0 device* placedTrees_1 [[buffer(0)]], CullViews_natural_0 constant* views_1 [[buffer(3)]], uint device* treeArgs_1 [[buffer(2)]], Tree_natural_0 device* culled_1 [[buffer(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->info_0 = info_1;
    (&kernelContext_0)->placed_0 = placed_1;
    (&kernelContext_0)->placedTrees_0 = placedTrees_1;
    (&kernelContext_0)->views_0 = views_1;
    (&kernelContext_0)->treeArgs_0 = treeArgs_1;
    (&kernelContext_0)->culled_0 = culled_1;
    uint2 gid_1 = gid_0.xy;
    uint type_0 = gid_1.y;
    uint slot_0 = gid_1.x;
    uint4 _S3 = *info_1;
    uint capacity_0 = (*info_1).x;
    uint types_0 = (*info_1).y;
    bool _S4;
    if(type_0 >= types_0)
    {
        _S4 = true;
    }
    else
    {
        _S4 = slot_0 >= ((&kernelContext_0)->placed_0)[type_0 * 5U + 1U];
    }
    if(_S4)
    {
        return;
    }
    Tree_natural_0 tree_0 = (&kernelContext_0)->placedTrees_0[type_0 * capacity_0 + slot_0];
    float4 _S5 = float4(tree_0.base_0) ;
    float s_0 = _S5.w;
    float3 _S6 = _S5.xyz;
    bool _S7 = (_S3.w) == 1U;
    float _S8;
    if(_S7)
    {
        _S8 = 4.5f;
    }
    else
    {
        _S8 = 6.75f;
    }
    float3 _S9 = _S6 + float3(0.0f, _S8 * s_0, 0.0f);
    if(_S7)
    {
        _S8 = 5.8000001907348633f;
    }
    else
    {
        _S8 = 7.5999999046325684f;
    }
    float _S10 = _S8 * s_0;
    uint v_0 = 0U;
    for(;;)
    {
        if(v_0 < (_S3.z))
        {
        }
        else
        {
            break;
        }
        if(!sphereInView_0(_S9, _S10, matrix<float,int(4),int(4)> ((&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(0)][int(0)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(1)][int(0)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(2)][int(0)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(3)][int(0)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(0)][int(1)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(1)][int(1)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(2)][int(1)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(3)][int(1)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(0)][int(2)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(1)][int(2)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(2)][int(2)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(3)][int(2)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(0)][int(3)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(1)][int(3)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(2)][int(3)], (&(&kernelContext_0)->views_0->m_1)->data_1[v_0].data_0[int(3)][int(3)])))
        {
            v_0 = v_0 + 1U;
            continue;
        }
        uint list_0 = v_0 * types_0 + type_0;
        uint index_1 = atomicAdd_0((&kernelContext_0)->treeArgs_0, list_0 * 5U + 1U, 1U);
        *((&kernelContext_0)->culled_0+(list_0 * capacity_0 + index_1)) = tree_0;
        v_0 = v_0 + 1U;
    }
    return;
}
} // namespace trees_cull

namespace tree_vertex {
float4 hash4_0(int2 c_0, uint seed_0)
{
    uint4 _S1 = uint4((as_type<uint2>((c_0))), seed_0, seed_0 ^ 2654435769U) * uint4(1664525U)  + uint4(1013904223U) ;
    thread uint4 v_0 = _S1;
    v_0.x = v_0.x + _S1.y * _S1.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    uint4 _S2 = v_0 ^ (v_0 >> (uint4(16U) ));
    v_0 = _S2;
    v_0.x = v_0.x + _S2.y * _S2.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    return float4(v_0) * float4(2.32830643653869629e-10f) ;
}

struct tree_vertex_Result_0
{
    float4 position_0 [[position]];
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float heightFraction_0 [[user(_SLANG_ATTR_2)]];
    float foliage_0 [[user(_SLANG_ATTR_3)]];
    float variation_0 [[user(_SLANG_ATTR_4)]];
    float radial_0 [[user(_SLANG_ATTR_5)]];
    float branch_0 [[user(_SLANG_ATTR_6)]];
};

struct Tree_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct KernelContext_0
{
    Tree_natural_0 device* treeInstances_0;
    VegetationUniforms_natural_0 constant* u_0;
};

struct TreeOut_0
{
    float4 position_1;
    float3 worldPos_1;
    float3 normal_1;
    float heightFraction_1;
    float foliage_1;
    float variation_1;
    float radial_1;
    float branch_1;
};

[[vertex]] tree_vertex_Result_0 tree_vertex(uint vid_0 [[vertex_id]], uint iid_0 [[instance_id]], uint base_instance_0 [[base_instance]], Tree_natural_0 device* treeInstances_1 [[buffer(1)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->treeInstances_0 = treeInstances_1;
    (&kernelContext_0)->u_0 = u_1;
    uint _S3 = iid_0 - base_instance_0;
    Tree_natural_0 tree_0 = treeInstances_1[_S3];
    float4 _S4 = float4(tree_0.base_0) ;
    float s_0 = _S4.w;
    thread float3 local_0;
    thread float3 normal_2;
    float branch_2;
    float radial_2;
    float foliage_2;
    if(vid_0 < 36U)
    {
        uint corner_0 = vid_0 % 6U;
        uint2 _S5 = uint2(1U, 0U);
        uint2 _S6 = uint2(0U, 1U);
        array<uint2, int(6)> pick_0 = { { uint2(0U, 0U), _S5, _S6, _S5, uint2(1U, 1U), _S6 } };
        float a_0 = float(vid_0 / 6U + pick_0[corner_0].x) / 6.0f * 2.0f * 3.1415927410125732f;
        bool _S7 = (pick_0[corner_0].y) == 1U;
        if(_S7)
        {
            branch_2 = 0.5f;
        }
        else
        {
            branch_2 = 1.0f;
        }
        float radius_0 = 0.2800000011920929f * branch_2;
        float _S8 = cos(a_0);
        float _S9 = _S8 * radius_0;
        if(_S7)
        {
            branch_2 = 9.0f;
        }
        else
        {
            branch_2 = 0.0f;
        }
        float _S10 = sin(a_0);
        local_0 = float3(_S9, branch_2, _S10 * radius_0);
        normal_2 = float3(_S8, 0.0f, _S10);
        branch_2 = 0.0f;
        radial_2 = 0.0f;
        foliage_2 = 0.0f;
    }
    else
    {
        uint v_1 = vid_0 - 36U;
        uint tier_0 = v_1 / 90U;
        uint tri_0 = v_1 % 90U / 3U;
        uint corner_1 = v_1 % 3U;
        float _S11 = float(tier_0);
        float f_0 = _S11 / 4.0f;
        float base_1 = mix(1.8999999761581421f, 9.3999996185302734f, f_0);
        if(tier_0 == 4U)
        {
            branch_2 = 4.0999999046325684f;
        }
        else
        {
            branch_2 = 3.0999999046325684f;
        }
        float top_0 = base_1 + branch_2;
        float R_0 = mix(3.0f, 1.1000000238418579f, f_0) * (0.89999997615814209f + 0.20000000298023224f * (float4(tree_0.shape_0) ).y);
        uint side_0;
        uint ring_0;
        if(tri_0 < 10U)
        {
            if(corner_1 == 0U)
            {
                side_0 = 0U;
            }
            else
            {
                side_0 = 1U;
            }
            if(corner_1 == 2U)
            {
                ring_0 = 1U;
            }
            else
            {
                ring_0 = 0U;
            }
            uint _S12 = side_0;
            side_0 = tri_0 + ring_0;
            ring_0 = _S12;
        }
        else
        {
            uint _S13 = tri_0 - 10U;
            uint2 _S14 = uint2(1U, 0U);
            uint2 _S15 = uint2(2U, 1U);
            array<uint2, int(6)> quadCorners_0 = { { _S14, uint2(2U, 0U), _S15, _S14, _S15, uint2(1U, 1U) } };
            uint _S16 = (_S13 & 1U) * 3U + corner_1;
            uint _S17 = quadCorners_0[_S16].x;
            side_0 = _S13 / 2U + quadCorners_0[_S16].y;
            ring_0 = _S17;
        }
        float _S18 = float(side_0);
        float _S19 = _S11 * 0.89999997615814209f;
        float a_1 = _S18 / 10.0f * 2.0f * 3.1415927410125732f + _S19;
        float h_0 = hash4_0(int2(int(_S3), int(side_0 % 10U + tier_0 * 10U)), 5U).x;
        if((side_0 & 1U) != 0U)
        {
            branch_2 = 0.72000002861022949f;
        }
        else
        {
            branch_2 = 1.0f;
        }
        float spoke_0 = branch_2 * (0.81999999284744263f + 0.36000001430511475f * h_0);
        if(ring_0 == 0U)
        {
            float _S20 = float(tri_0) + 0.5f;
            float ac_0 = _S20 / 10.0f * 2.0f * 3.1415927410125732f + _S19;
            local_0 = float3(0.0f, top_0, 0.0f);
            normal_2 = normalize(float3(cos(ac_0), 1.6000000238418579f, sin(ac_0)));
            branch_2 = _S20;
            radial_2 = 0.0f;
        }
        else
        {
            if(ring_0 == 1U)
            {
                float _S21 = cos(a_1);
                float _S22 = sin(a_1);
                local_0 = float3(_S21 * R_0 * 0.5f * spoke_0, mix(top_0, base_1, 0.41999998688697815f), _S22 * R_0 * 0.5f * spoke_0);
                normal_2 = normalize(float3(_S21, 1.0f, _S22));
                branch_2 = 0.5f;
            }
            else
            {
                float _S23 = cos(a_1);
                float _S24 = sin(a_1);
                local_0 = float3(_S23 * R_0 * spoke_0, base_1 - 0.69999998807907104f * spoke_0 * spoke_0, _S24 * R_0 * spoke_0);
                normal_2 = normalize(float3(_S23, 0.30000001192092896f, _S24));
                branch_2 = 1.0f;
            }
            float _S25 = branch_2;
            branch_2 = _S18;
            radial_2 = _S25;
        }
        foliage_2 = 1.0f;
    }
    float4 _S26 = float4(tree_0.shape_0) ;
    float rot_0 = _S26.x;
    float _S27 = cos(rot_0);
    float _S28 = sin(rot_0);
    matrix<float,int(2),int(2)>  Rm_0 = matrix<float,int(2),int(2)> (float2(_S27, _S28), float2(- _S28, _S27));
    local_0.xz = (((Rm_0) * (local_0.xz)));
    normal_2.xz = (((Rm_0) * (normal_2.xz)));
    float heightFraction_2 = local_0.y / 13.5f;
    float time_0 = (&kernelContext_0)->u_0->cameraPosition_0.w;
    float _S29 = _S26.z;
    float3 _S30 = float3(s_0) ;
    float3 p_0 = _S4.xyz + local_0 * _S30 + float3((&kernelContext_0)->u_0->wind_0.x, 0.0f, (&kernelContext_0)->u_0->wind_0.y) * float3((sin(time_0 * 0.89999997615814209f + _S29) * 0.11999999731779099f * (&kernelContext_0)->u_0->wind_0.z * heightFraction_2 * heightFraction_2 * 1.2999999523162842f + sin(time_0 * 2.7000000476837158f + _S29 * 3.0f + branch_2 * 1.7000000476837158f) * 0.039999999105930328f * (&kernelContext_0)->u_0->wind_0.z * radial_2))  * _S30;
    thread TreeOut_0 o_0;
    (&o_0)->position_1 = (((float4(p_0, 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(3)]))));
    (&o_0)->worldPos_1 = p_0;
    (&o_0)->normal_1 = normal_2;
    (&o_0)->heightFraction_1 = heightFraction_2;
    (&o_0)->foliage_1 = foliage_2;
    (&o_0)->variation_1 = _S26.y;
    (&o_0)->radial_1 = radial_2;
    (&o_0)->branch_1 = branch_2;
    TreeOut_0 _S31 = o_0;
    thread tree_vertex_Result_0 _S32;
    (&_S32)->position_0 = _S31.position_1;
    (&_S32)->worldPos_0 = _S31.worldPos_1;
    (&_S32)->normal_0 = _S31.normal_1;
    (&_S32)->heightFraction_0 = _S31.heightFraction_1;
    (&_S32)->foliage_0 = _S31.foliage_1;
    (&_S32)->variation_0 = _S31.variation_1;
    (&_S32)->radial_0 = _S31.radial_1;
    (&_S32)->branch_0 = _S31.branch_1;
    return _S32;
}
} // namespace tree_vertex

namespace tree_fragment {
float3 srgbToLinear_0(float3 c_0)
{
    return pow(c_0, float3(2.2000000476837158f) );
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0
{
    array<_MatrixStorage_float4x4_ColMajornatural_0, int(3)> data_1;
};

struct ShadowUniforms_natural_0
{
    _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0 cascades_0;
    float4 splits_0;
    float4 texel_0;
};

struct KernelContext_0
{
    texture3d<float, access::sample> fragmentNoise_0;
    sampler linearRepeat_0;
    VegetationUniforms_natural_0 constant* u_0;
    ShadowUniforms_natural_0 constant* shadows_0;
    sampler linearClamp_0;
    sampler shadowCompareSampler_0;
    sampler skySampler_0;
    texture2d<float, access::sample> cloudShadow_0;
    texture2d<float, access::sample> skyView_0;
    texture2d<float, access::sample> terrainLighting_0;
    texture2d_array<float, access::sample> shadowMap_0;
};

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_0)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_0->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float heightFraction_0 [[user(_SLANG_ATTR_2)]];
    float foliage_0 [[user(_SLANG_ATTR_3)]];
    float variation_0 [[user(_SLANG_ATTR_4)]];
    float radial_0 [[user(_SLANG_ATTR_5)]];
    float branch_0 [[user(_SLANG_ATTR_6)]];
};

float objectShadow_0(float3 _S1, float3 _S2, float _S3, texture2d_array<float, access::sample> _S4, KernelContext_0 thread* kernelContext_1)
{
    float4 _S5 = kernelContext_1->shadows_0->splits_0;
    uint c_1;
    if(_S3 < (kernelContext_1->shadows_0->splits_0.x))
    {
        c_1 = 0U;
    }
    else
    {
        if(_S3 < (_S5.y))
        {
            c_1 = 1U;
        }
        else
        {
            c_1 = 2U;
        }
    }
    float _S6 = _S5.z;
    if(_S3 > _S6)
    {
        return 1.0f;
    }
    float4 lp_0 = (((float4(_S1 + _S2 * float3(kernelContext_1->shadows_0->texel_0[c_1])  * float3(1.5f) , 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(0)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(1)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(2)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(3)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(3)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(3)], (&kernelContext_1->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(3)]))));
    float2 uv_0 = float2(lp_0.x * 0.5f + 0.5f, 0.5f - lp_0.y * 0.5f);
    float z_0 = lp_0.z - 0.00039999998989515007f;
    thread uint mapW_0;
    thread uint mapH_0;
    thread uint mapLayers_0;
    (*((&mapW_0)) = (_S4).get_width(0)),(*((&mapH_0)) = (_S4).get_height(0)),(*((&mapLayers_0)) = (_S4).get_array_size());
    float2 ts_0 = float2(0.5f)  / float2(float(mapW_0), float(mapH_0));
    float _S7 = ts_0.x;
    float _S8 = - _S7;
    float _S9 = ts_0.y;
    float _S10 = - _S9;
    float _S11 = float(c_1);
    float3 _S12 = float3(uv_0 + float2(_S8, _S10), _S11);
    depth2d_array<float, access::sample> _S13;
    {
        auto _slang_ordinary_texture = _S4;
        _S13 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S14 = ((_S13).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S12)).xy, uint(((_S12)).z), (z_0), level((0.0f))));
    float3 _S15 = float3(uv_0 + float2(_S7, _S10), _S11);
    depth2d_array<float, access::sample> _S16;
    {
        auto _slang_ordinary_texture = _S4;
        _S16 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S17 = ((_S16).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S15)).xy, uint(((_S15)).z), (z_0), level((0.0f))));
    float _S18 = _S14 + _S17;
    float3 _S19 = float3(uv_0 + float2(_S8, _S9), _S11);
    depth2d_array<float, access::sample> _S20;
    {
        auto _slang_ordinary_texture = _S4;
        _S20 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S21 = ((_S20).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S19)).xy, uint(((_S19)).z), (z_0), level((0.0f))));
    float _S22 = _S18 + _S21;
    float3 _S23 = float3(uv_0 + float2(_S7, _S9), _S11);
    depth2d_array<float, access::sample> _S24;
    {
        auto _slang_ordinary_texture = _S4;
        _S24 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S25 = ((_S24).sample_compare((kernelContext_1->shadowCompareSampler_0), ((_S23)).xy, uint(((_S23)).z), (z_0), level((0.0f))));
    return mix(0.25f * (_S22 + _S25), 1.0f, smoothstep(_S6 * 0.80000001192092896f, _S6, _S3));
}

float3 shadeVegetation_0(float3 _S26, float3 _S27, float3 _S28, float _S29, float _S30, float _S31, float _S32, float _S33, texture2d<float, access::sample> _S34, texture2d<float, access::sample> _S35, texture2d<float, access::sample> _S36, texture2d_array<float, access::sample> _S37, KernelContext_0 thread* kernelContext_2)
{
    float3 L_0 = normalize(kernelContext_2->u_0->sunDirection_0.xyz);
    float3 toCamera_0 = kernelContext_2->u_0->cameraPosition_0.xyz - _S26;
    float dist_0 = length(toCamera_0);
    float3 V_0 = toCamera_0 / float3(dist_0) ;
    float2 _S38 = _S26.xz;
    float _S39 = _S26.y;
    float4 _S40 = kernelContext_2->u_0->terrain_0;
    float2 _S41 = float2(0.5f) ;
    float4 _S42 = kernelContext_2->u_0->sunColor_0;
    float _S43 = kernelContext_2->u_0->sunColor_0.w;
    float4 tl_0 = ((_S36).sample((kernelContext_2->linearClamp_0), (((_S38 + float2(kernelContext_2->u_0->terrain_0.x) ) / float2(kernelContext_2->u_0->terrain_0.y)  + _S41) / float2(float(textureSize_0(_S36).x)) ), level((0.0f))));
    float sun_0 = ((_S34).sample((kernelContext_2->linearClamp_0), ((_S38 - L_0.xz * float2((_S39 / L_0.y)) ) / float2((2.0f * kernelContext_2->u_0->terrain_0.z))  + _S41), level((0.0f)))).x * _S43 * saturate((_S39 - tl_0.x) / (1.0f + tl_0.y * 0.029999999329447746f) + 0.5f);
    float _S44 = objectShadow_0(_S26, _S27, dist_0, _S37, kernelContext_2);
    float sun_1 = sun_0 * mix(_S44, 1.0f, _S33);
    float ao_0 = tl_0.z * _S29;
    float _S45 = dot(_S27, L_0);
    float NdotL_0 = saturate((_S45 + _S31) / (1.0f + _S31));
    float highlight_0 = _S32 * pow(saturate(dot(_S27, normalize(L_0 + V_0))), 24.0f) * NdotL_0;
    float backlight_0 = _S30 * pow(saturate(dot(- V_0, L_0)), 3.0f);
    float through_0 = _S30 * 0.5f * saturate(- _S45);
    float3 _S46 = sampleSky_0(float3(0.0f, 1.0f, 0.0f), L_0, _S35, kernelContext_2);
    float3 _S47 = _S42.xyz;
    float3 _S48 = float3(3.1415927410125732f) ;
    float3 color_0 = _S28 / _S48 * (_S47 * float3((sun_1 * (NdotL_0 + backlight_0 + through_0) + _S30 * (0.059999998658895493f + 0.10000000149011612f * sun_1) * _S43))  + _S46 * _S48 * float3(ao_0)  * float3(_S40.w) ) + _S47 * float3(sun_1)  * float3(highlight_0) ;
    float3 _S49 = sampleSky_0(normalize(float3(- V_0.x, max(- V_0.y, 0.029999999329447746f), - V_0.z)), L_0, _S35, kernelContext_2);
    return mix(color_0, _S49, float3((1.0f - exp(- dist_0 * kernelContext_2->u_0->wind_0.w))) );
}

[[fragment]] pixelOutput_0 tree_fragment(pixelInput_0 _S50 [[stage_in]], float4 position_0 [[position]], texture3d<float, access::sample> fragmentNoise_1 [[texture(3)]], sampler linearRepeat_1 [[sampler(1)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], ShadowUniforms_natural_0 constant* shadows_1 [[buffer(1)]], sampler linearClamp_1 [[sampler(0)]], sampler shadowCompareSampler_1 [[sampler(3)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> cloudShadow_1 [[texture(0)]], texture2d<float, access::sample> skyView_2 [[texture(1)]], texture2d<float, access::sample> terrainLighting_1 [[texture(2)]], texture2d_array<float, access::sample> shadowMap_1 [[texture(4)]])
{
    thread KernelContext_0 kernelContext_3;
    (&kernelContext_3)->fragmentNoise_0 = fragmentNoise_1;
    (&kernelContext_3)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_3)->u_0 = u_1;
    (&kernelContext_3)->shadows_0 = shadows_1;
    (&kernelContext_3)->linearClamp_0 = linearClamp_1;
    (&kernelContext_3)->shadowCompareSampler_0 = shadowCompareSampler_1;
    (&kernelContext_3)->skySampler_0 = skySampler_1;
    (&kernelContext_3)->cloudShadow_0 = cloudShadow_1;
    (&kernelContext_3)->skyView_0 = skyView_2;
    (&kernelContext_3)->terrainLighting_0 = terrainLighting_1;
    (&kernelContext_3)->shadowMap_0 = shadowMap_1;
    float3 n_0 = normalize(_S50.normal_0);
    float3 n_1;
    float3 albedo_0;
    float occlusion_0;
    float translucency_0;
    if((_S50.foliage_0) > 0.5f)
    {
        float ridge_0 = 0.5f + 0.5f * cos(_S50.branch_0 * 2.0f * 3.1415927410125732f);
        float clumps_0 = (((&kernelContext_3)->fragmentNoise_0).sample(((&kernelContext_3)->linearRepeat_0), (_S50.worldPos_0 * float3(0.80000001192092896f) ), level((0.0f)))).y * 0.60000002384185791f + (((&kernelContext_3)->fragmentNoise_0).sample(((&kernelContext_3)->linearRepeat_0), (_S50.worldPos_0 * float3(2.2999999523162842f) ), level((0.0f)))).x * 0.40000000596046448f;
        float3 _S51 = float3(_S50.variation_0) ;
        float3 _S52 = srgbToLinear_0(mix(mix(float3(0.10000000149011612f, 0.18000000715255737f, 0.14000000059604645f), float3(0.17000000178813934f, 0.23999999463558197f, 0.10000000149011612f), _S51), mix(float3(0.2199999988079071f, 0.31999999284744263f, 0.15999999642372131f), float3(0.33000001311302185f, 0.38999998569488525f, 0.15000000596046448f), _S51), float3((smoothstep(0.60000002384185791f, 1.0f, _S50.radial_0) * smoothstep(0.34999999403953552f, 0.75f, clumps_0 * 0.60000002384185791f + ridge_0 * 0.40000000596046448f) * 0.69999998807907104f)) ) * float3((0.75f + 0.5f * (((&kernelContext_3)->fragmentNoise_0).sample(((&kernelContext_3)->linearRepeat_0), (_S50.worldPos_0 * float3(0.20999999344348907f) ), level((0.0f)))).z)) );
        float3 g_0 = normalize(cross(dfdx(_S50.worldPos_0), dfdy(_S50.worldPos_0)));
        if((dot(g_0, normalize((&kernelContext_3)->u_0->cameraPosition_0.xyz - _S50.worldPos_0))) < 0.0f)
        {
            n_1 = - g_0;
        }
        else
        {
            n_1 = g_0;
        }
        float underside_0 = smoothstep(0.05000000074505806f, -0.34999999403953552f, n_1.y);
        float _S53 = mix(0.40000000596046448f, 1.0f, pow(_S50.radial_0, 0.69999998807907104f)) * mix(0.69999998807907104f, 1.0f, _S50.heightFraction_0) * (0.69999998807907104f + 0.30000001192092896f * ridge_0) * (1.0f - 0.40000000596046448f * underside_0);
        float _S54 = mix(0.20000000298023224f, 0.55000001192092896f, _S50.radial_0);
        n_1 = normalize(normalize(mix(n_0, float3(n_0.x, - abs(n_0.y), n_0.z), float3(underside_0) )) + (float3(clumps_0, 0.5f, 1.0f - clumps_0) - float3(0.5f) ) * float3(0.69999998807907104f) );
        albedo_0 = _S52;
        occlusion_0 = _S53;
        translucency_0 = _S54;
    }
    else
    {
        float3 _S55 = srgbToLinear_0(float3(0.28999999165534973f, 0.20999999344348907f, 0.15000000596046448f) * float3((0.60000002384185791f + 0.60000002384185791f * (((&kernelContext_3)->fragmentNoise_0).sample(((&kernelContext_3)->linearRepeat_0), (_S50.worldPos_0 * float3(3.0f, 0.40000000596046448f, 3.0f)), level((0.0f)))).x)) );
        n_1 = n_0;
        albedo_0 = _S55;
        occlusion_0 = 0.34999999403953552f;
        translucency_0 = 0.0f;
    }
    float3 _S56 = shadeVegetation_0(_S50.worldPos_0, n_1, albedo_0, occlusion_0, translucency_0, _S50.foliage_0 * 0.44999998807907104f, 0.0f, _S50.foliage_0 * mix(0.11999999731779099f, 0.30000001192092896f, _S50.radial_0), (&kernelContext_3)->cloudShadow_0, (&kernelContext_3)->skyView_0, (&kernelContext_3)->terrainLighting_0, (&kernelContext_3)->shadowMap_0, &kernelContext_3);
    pixelOutput_0 _S57 = { float4(_S56, 1.0f) };
    return _S57;
}
} // namespace tree_fragment

namespace tree_mesh_vertex {
bool isLeaf_0(float2 uv_0)
{
    return (uv_0.x) < 0.64999997615814209f;
}

struct tree_mesh_vertex_Result_0
{
    float4 position_0 [[position]];
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float3 crown_0 [[user(_SLANG_ATTR_2)]];
    float2 uv_1 [[user(_SLANG_ATTR_3)]];
    float heightFraction_0 [[user(_SLANG_ATTR_4)]];
    float variation_0 [[user(_SLANG_ATTR_5)]];
};

struct Tree_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct MeshVertex_natural_0
{
    packed_float3 position_1;
    packed_float3 normal_1;
    packed_float2 uv_2;
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct KernelContext_0
{
    Tree_natural_0 device* treeInstances_0;
    MeshVertex_natural_0 device* vertices_0;
    VegetationUniforms_natural_0 constant* u_0;
};

struct TreeMeshOut_0
{
    float4 position_2;
    float3 worldPos_1;
    float3 normal_2;
    float3 crown_1;
    float2 uv_3;
    float heightFraction_1;
    float variation_1;
};

[[vertex]] tree_mesh_vertex_Result_0 tree_mesh_vertex(uint vid_0 [[vertex_id]], uint iid_0 [[instance_id]], uint base_instance_0 [[base_instance]], Tree_natural_0 device* treeInstances_1 [[buffer(1)]], MeshVertex_natural_0 device* vertices_1 [[buffer(2)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->treeInstances_0 = treeInstances_1;
    (&kernelContext_0)->vertices_0 = vertices_1;
    (&kernelContext_0)->u_0 = u_1;
    Tree_natural_0 tree_0 = treeInstances_1[iid_0 - base_instance_0];
    MeshVertex_natural_0 v_0 = vertices_1[vid_0];
    float4 _S1 = float4(tree_0.base_0) ;
    float s_0 = _S1.w;
    float3 _S2 = float3(v_0.position_1) ;
    thread float3 local_0 = _S2;
    float3 _S3 = float3(v_0.normal_1) ;
    thread float3 normal_3 = _S3;
    float3 _S4 = _S2 - float3(0.0f, 5.4000000953674316f, 0.0f);
    thread float3 crown_2 = _S4;
    float4 _S5 = float4(tree_0.shape_0) ;
    float rot_0 = _S5.x;
    float _S6 = cos(rot_0);
    float _S7 = sin(rot_0);
    matrix<float,int(2),int(2)>  Rm_0 = matrix<float,int(2),int(2)> (float2(_S6, _S7), float2(- _S7, _S6));
    local_0.xz = (((Rm_0) * (_S2.xz)));
    normal_3.xz = (((Rm_0) * (_S3.xz)));
    crown_2.xz = (((Rm_0) * (_S4.xz)));
    float heightFraction_2 = saturate(local_0.y / 9.0f);
    float time_0 = u_1->cameraPosition_0.w;
    float _S8 = _S5.z;
    float sway_0 = sin(time_0 * 0.89999997615814209f + _S8) * 0.11999999731779099f * u_1->wind_0.z * heightFraction_2 * heightFraction_2;
    float2 _S9 = float2(v_0.uv_2) ;
    float leaf_0;
    if(isLeaf_0(_S9))
    {
        leaf_0 = 1.0f;
    }
    else
    {
        leaf_0 = 0.0f;
    }
    float3 _S10 = float3(s_0) ;
    float3 p_0 = _S1.xyz + local_0 * _S10 + float3(u_1->wind_0.x, 0.0f, u_1->wind_0.y) * float3((sway_0 * 1.2999999523162842f + sin(time_0 * 3.0999999046325684f + _S8 * 3.0f + dot(local_0, float3(1.7000000476837158f, 1.1000000238418579f, 1.2999999523162842f))) * 0.05000000074505806f * u_1->wind_0.z * leaf_0))  * _S10;
    thread TreeMeshOut_0 o_0;
    (&o_0)->position_2 = (((float4(p_0, 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(3)]))));
    (&o_0)->worldPos_1 = p_0;
    (&o_0)->normal_2 = normal_3;
    (&o_0)->crown_1 = crown_2;
    (&o_0)->uv_3 = _S9;
    (&o_0)->heightFraction_1 = heightFraction_2;
    (&o_0)->variation_1 = _S5.y;
    TreeMeshOut_0 _S11 = o_0;
    thread tree_mesh_vertex_Result_0 _S12;
    (&_S12)->position_0 = _S11.position_2;
    (&_S12)->worldPos_0 = _S11.worldPos_1;
    (&_S12)->normal_0 = _S11.normal_2;
    (&_S12)->crown_0 = _S11.crown_1;
    (&_S12)->uv_1 = _S11.uv_3;
    (&_S12)->heightFraction_0 = _S11.heightFraction_1;
    (&_S12)->variation_0 = _S11.variation_1;
    return _S12;
}
} // namespace tree_mesh_vertex

namespace tree_mesh_fragment {
bool isLeaf_0(float2 uv_0)
{
    return (uv_0.x) < 0.64999997615814209f;
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0
{
    array<_MatrixStorage_float4x4_ColMajornatural_0, int(3)> data_1;
};

struct ShadowUniforms_natural_0
{
    _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0 cascades_0;
    float4 splits_0;
    float4 texel_0;
};

struct KernelContext_0
{
    texture2d<float, access::sample> treeTexture_0;
    sampler anisoRepeat_0;
    VegetationUniforms_natural_0 constant* u_0;
    ShadowUniforms_natural_0 constant* shadows_0;
    sampler linearClamp_0;
    sampler shadowCompareSampler_0;
    sampler skySampler_0;
    texture2d<float, access::sample> cloudShadow_0;
    texture2d<float, access::sample> skyView_0;
    texture2d<float, access::sample> terrainLighting_0;
    texture2d_array<float, access::sample> shadowMap_0;
};

float leafAlpha_0(texture2d<float, access::sample> tex_0, float2 uv_1, float a_0, KernelContext_0 thread* kernelContext_0)
{
    return a_0 * (1.0f + max(tex_0.calculate_unclamped_lod(kernelContext_0->anisoRepeat_0, uv_1), 0.0f) * 0.30000001192092896f);
}

float3 srgbToLinear_0(float3 c_0)
{
    return pow(c_0, float3(2.2000000476837158f) );
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_1)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_1->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float3 crown_0 [[user(_SLANG_ATTR_2)]];
    float2 uv_2 [[user(_SLANG_ATTR_3)]];
    float heightFraction_0 [[user(_SLANG_ATTR_4)]];
    float variation_0 [[user(_SLANG_ATTR_5)]];
};

float objectShadow_0(float3 _S1, float3 _S2, float _S3, texture2d_array<float, access::sample> _S4, KernelContext_0 thread* kernelContext_2)
{
    float4 _S5 = kernelContext_2->shadows_0->splits_0;
    uint c_1;
    if(_S3 < (kernelContext_2->shadows_0->splits_0.x))
    {
        c_1 = 0U;
    }
    else
    {
        if(_S3 < (_S5.y))
        {
            c_1 = 1U;
        }
        else
        {
            c_1 = 2U;
        }
    }
    float _S6 = _S5.z;
    if(_S3 > _S6)
    {
        return 1.0f;
    }
    float4 lp_0 = (((float4(_S1 + _S2 * float3(kernelContext_2->shadows_0->texel_0[c_1])  * float3(1.5f) , 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(3)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(3)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(3)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(3)]))));
    float2 uv_3 = float2(lp_0.x * 0.5f + 0.5f, 0.5f - lp_0.y * 0.5f);
    float z_0 = lp_0.z - 0.00039999998989515007f;
    thread uint mapW_0;
    thread uint mapH_0;
    thread uint mapLayers_0;
    (*((&mapW_0)) = (_S4).get_width(0)),(*((&mapH_0)) = (_S4).get_height(0)),(*((&mapLayers_0)) = (_S4).get_array_size());
    float2 ts_0 = float2(0.5f)  / float2(float(mapW_0), float(mapH_0));
    float _S7 = ts_0.x;
    float _S8 = - _S7;
    float _S9 = ts_0.y;
    float _S10 = - _S9;
    float _S11 = float(c_1);
    float3 _S12 = float3(uv_3 + float2(_S8, _S10), _S11);
    depth2d_array<float, access::sample> _S13;
    {
        auto _slang_ordinary_texture = _S4;
        _S13 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S14 = ((_S13).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S12)).xy, uint(((_S12)).z), (z_0), level((0.0f))));
    float3 _S15 = float3(uv_3 + float2(_S7, _S10), _S11);
    depth2d_array<float, access::sample> _S16;
    {
        auto _slang_ordinary_texture = _S4;
        _S16 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S17 = ((_S16).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S15)).xy, uint(((_S15)).z), (z_0), level((0.0f))));
    float _S18 = _S14 + _S17;
    float3 _S19 = float3(uv_3 + float2(_S8, _S9), _S11);
    depth2d_array<float, access::sample> _S20;
    {
        auto _slang_ordinary_texture = _S4;
        _S20 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S21 = ((_S20).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S19)).xy, uint(((_S19)).z), (z_0), level((0.0f))));
    float _S22 = _S18 + _S21;
    float3 _S23 = float3(uv_3 + float2(_S7, _S9), _S11);
    depth2d_array<float, access::sample> _S24;
    {
        auto _slang_ordinary_texture = _S4;
        _S24 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S25 = ((_S24).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S23)).xy, uint(((_S23)).z), (z_0), level((0.0f))));
    return mix(0.25f * (_S22 + _S25), 1.0f, smoothstep(_S6 * 0.80000001192092896f, _S6, _S3));
}

float3 shadeVegetation_0(float3 _S26, float3 _S27, float3 _S28, float _S29, float _S30, float _S31, float _S32, float _S33, texture2d<float, access::sample> _S34, texture2d<float, access::sample> _S35, texture2d<float, access::sample> _S36, texture2d_array<float, access::sample> _S37, KernelContext_0 thread* kernelContext_3)
{
    float3 L_0 = normalize(kernelContext_3->u_0->sunDirection_0.xyz);
    float3 toCamera_0 = kernelContext_3->u_0->cameraPosition_0.xyz - _S26;
    float dist_0 = length(toCamera_0);
    float3 V_0 = toCamera_0 / float3(dist_0) ;
    float2 _S38 = _S26.xz;
    float _S39 = _S26.y;
    float4 _S40 = kernelContext_3->u_0->terrain_0;
    float2 _S41 = float2(0.5f) ;
    float4 _S42 = kernelContext_3->u_0->sunColor_0;
    float _S43 = kernelContext_3->u_0->sunColor_0.w;
    float4 tl_0 = ((_S36).sample((kernelContext_3->linearClamp_0), (((_S38 + float2(kernelContext_3->u_0->terrain_0.x) ) / float2(kernelContext_3->u_0->terrain_0.y)  + _S41) / float2(float(textureSize_0(_S36).x)) ), level((0.0f))));
    float sun_0 = ((_S34).sample((kernelContext_3->linearClamp_0), ((_S38 - L_0.xz * float2((_S39 / L_0.y)) ) / float2((2.0f * kernelContext_3->u_0->terrain_0.z))  + _S41), level((0.0f)))).x * _S43 * saturate((_S39 - tl_0.x) / (1.0f + tl_0.y * 0.029999999329447746f) + 0.5f);
    float _S44 = objectShadow_0(_S26, _S27, dist_0, _S37, kernelContext_3);
    float sun_1 = sun_0 * mix(_S44, 1.0f, _S33);
    float ao_0 = tl_0.z * _S29;
    float _S45 = dot(_S27, L_0);
    float NdotL_0 = saturate((_S45 + _S31) / (1.0f + _S31));
    float highlight_0 = _S32 * pow(saturate(dot(_S27, normalize(L_0 + V_0))), 24.0f) * NdotL_0;
    float backlight_0 = _S30 * pow(saturate(dot(- V_0, L_0)), 3.0f);
    float through_0 = _S30 * 0.5f * saturate(- _S45);
    float3 _S46 = sampleSky_0(float3(0.0f, 1.0f, 0.0f), L_0, _S35, kernelContext_3);
    float3 _S47 = _S42.xyz;
    float3 _S48 = float3(3.1415927410125732f) ;
    float3 color_0 = _S28 / _S48 * (_S47 * float3((sun_1 * (NdotL_0 + backlight_0 + through_0) + _S30 * (0.059999998658895493f + 0.10000000149011612f * sun_1) * _S43))  + _S46 * _S48 * float3(ao_0)  * float3(_S40.w) ) + _S47 * float3(sun_1)  * float3(highlight_0) ;
    float3 _S49 = sampleSky_0(normalize(float3(- V_0.x, max(- V_0.y, 0.029999999329447746f), - V_0.z)), L_0, _S35, kernelContext_3);
    return mix(color_0, _S49, float3((1.0f - exp(- dist_0 * kernelContext_3->u_0->wind_0.w))) );
}

[[fragment]] pixelOutput_0 tree_mesh_fragment(pixelInput_0 _S50 [[stage_in]], bool front_0 [[front_facing]], float4 position_0 [[position]], texture2d<float, access::sample> treeTexture_1 [[texture(5)]], sampler anisoRepeat_1 [[sampler(4)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], ShadowUniforms_natural_0 constant* shadows_1 [[buffer(1)]], sampler linearClamp_1 [[sampler(0)]], sampler shadowCompareSampler_1 [[sampler(3)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> cloudShadow_1 [[texture(0)]], texture2d<float, access::sample> skyView_2 [[texture(1)]], texture2d<float, access::sample> terrainLighting_1 [[texture(2)]], texture2d_array<float, access::sample> shadowMap_1 [[texture(4)]])
{
    thread KernelContext_0 kernelContext_4;
    (&kernelContext_4)->treeTexture_0 = treeTexture_1;
    (&kernelContext_4)->anisoRepeat_0 = anisoRepeat_1;
    (&kernelContext_4)->u_0 = u_1;
    (&kernelContext_4)->shadows_0 = shadows_1;
    (&kernelContext_4)->linearClamp_0 = linearClamp_1;
    (&kernelContext_4)->shadowCompareSampler_0 = shadowCompareSampler_1;
    (&kernelContext_4)->skySampler_0 = skySampler_1;
    (&kernelContext_4)->cloudShadow_0 = cloudShadow_1;
    (&kernelContext_4)->skyView_0 = skyView_2;
    (&kernelContext_4)->terrainLighting_0 = terrainLighting_1;
    (&kernelContext_4)->shadowMap_0 = shadowMap_1;
    float4 tex_1 = ((treeTexture_1).sample((anisoRepeat_1), (_S50.uv_2)));
    bool leaf_0 = isLeaf_0(_S50.uv_2);
    bool _S51;
    if(leaf_0)
    {
        float _S52 = leafAlpha_0((&kernelContext_4)->treeTexture_0, _S50.uv_2, tex_1.w, &kernelContext_4);
        _S51 = _S52 < 0.5f;
    }
    else
    {
        _S51 = false;
    }
    if(_S51)
    {
        discard_fragment();
    }
    float3 n_0 = normalize(_S50.normal_0);
    float3 n_1;
    if(!front_0)
    {
        n_1 = - n_0;
    }
    else
    {
        n_1 = n_0;
    }
    float3 albedo_0 = srgbToLinear_0(tex_1.xyz);
    float3 albedo_1;
    float occlusion_0;
    float translucency_0;
    float wrap_0;
    float leak_0;
    if(leaf_0)
    {
        float3 albedo_2 = albedo_0 * mix(float3(0.85000002384185791f, 1.0f, 0.94999998807907104f), float3(1.1000000238418579f, 1.0199999809265137f, 0.80000001192092896f), float3(_S50.variation_0) );
        float depth_0 = saturate(length(_S50.crown_0) / 4.0f);
        float _S53 = mix(0.44999998807907104f, 1.0f, depth_0) * mix(0.69999998807907104f, 1.0f, _S50.heightFraction_0);
        float _S54 = mix(0.10000000149011612f, 0.25f, depth_0);
        n_1 = normalize(n_1 * float3(0.5f)  + normalize(_S50.crown_0 + float3(0.0f, 0.5f, 0.0f)));
        occlusion_0 = _S53;
        translucency_0 = 0.5f;
        wrap_0 = 0.44999998807907104f;
        leak_0 = _S54;
        albedo_1 = albedo_2;
    }
    else
    {
        occlusion_0 = 0.40000000596046448f;
        translucency_0 = 0.0f;
        wrap_0 = 0.0f;
        leak_0 = 0.0f;
        albedo_1 = albedo_0;
    }
    float3 _S55 = shadeVegetation_0(_S50.worldPos_0, n_1, albedo_1, occlusion_0, translucency_0, wrap_0, 0.0f, leak_0, (&kernelContext_4)->cloudShadow_0, (&kernelContext_4)->skyView_0, (&kernelContext_4)->terrainLighting_0, (&kernelContext_4)->shadowMap_0, &kernelContext_4);
    pixelOutput_0 _S56 = { float4(_S55, 1.0f) };
    return _S56;
}
} // namespace tree_mesh_fragment

namespace tree_mesh_shadow_fragment {
bool isLeaf_0(float2 uv_0)
{
    return (uv_0.x) < 0.64999997615814209f;
}

struct KernelContext_0
{
    texture2d<float, access::sample> shadowTreeTexture_0;
    sampler anisoRepeat_0;
};

float leafAlpha_0(texture2d<float, access::sample> tex_0, float2 uv_1, float a_0, KernelContext_0 thread* kernelContext_0)
{
    return a_0 * (1.0f + max(tex_0.calculate_unclamped_lod(kernelContext_0->anisoRepeat_0, uv_1), 0.0f) * 0.30000001192092896f);
}

struct pixelInput_0
{
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float3 crown_0 [[user(_SLANG_ATTR_2)]];
    float2 uv_2 [[user(_SLANG_ATTR_3)]];
    float heightFraction_0 [[user(_SLANG_ATTR_4)]];
    float variation_0 [[user(_SLANG_ATTR_5)]];
};

[[fragment]] void tree_mesh_shadow_fragment(pixelInput_0 _S1 [[stage_in]], float4 position_0 [[position]], texture2d<float, access::sample> shadowTreeTexture_1 [[texture(0)]], sampler anisoRepeat_1 [[sampler(4)]])
{
    thread KernelContext_0 kernelContext_1;
    (&kernelContext_1)->shadowTreeTexture_0 = shadowTreeTexture_1;
    (&kernelContext_1)->anisoRepeat_0 = anisoRepeat_1;
    bool _S2;
    if(isLeaf_0(_S1.uv_2))
    {
        float _S3 = leafAlpha_0((&kernelContext_1)->shadowTreeTexture_0, _S1.uv_2, (((&kernelContext_1)->shadowTreeTexture_0).sample(((&kernelContext_1)->anisoRepeat_0), (_S1.uv_2))).w, &kernelContext_1);
        _S2 = _S3 < 0.5f;
    }
    else
    {
        _S2 = false;
    }
    if(_S2)
    {
        discard_fragment();
    }
    return;
}
} // namespace tree_mesh_shadow_fragment

namespace grass_mesh_generate {
float4 hash4_0(int2 c_0, uint seed_0)
{
    uint4 _S1 = uint4((as_type<uint2>((c_0))), seed_0, seed_0 ^ 2654435769U) * uint4(1664525U)  + uint4(1013904223U) ;
    thread uint4 v_0 = _S1;
    v_0.x = v_0.x + _S1.y * _S1.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    uint4 _S2 = v_0 ^ (v_0 >> (uint4(16U) ));
    v_0 = _S2;
    v_0.x = v_0.x + _S2.y * _S2.w;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    v_0.w = v_0.w + v_0.y * v_0.z;
    return float4(v_0) * float4(2.32830643653869629e-10f) ;
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float groundHeight_0(float2 xz_0, float halfSize_0, float cell_0, texture2d<float, access::sample> hm_0)
{
    float2 g_0 = clamp((xz_0 + float2(halfSize_0) ) / float2(cell_0) , float2(0.0f) , float2((float(textureSize_0(hm_0).x - 1U) - 0.0010000000474974513f)) );
    float2 _S3 = floor(g_0);
    uint2 _S4 = uint2(_S3);
    float2 f_0 = g_0 - _S3;
    int3 _S5 = int3(uint3(_S4, 0U));
    int3 _S6 = int3(uint3(_S4 + uint2(1U, 0U), 0U));
    int3 _S7 = int3(uint3(_S4 + uint2(0U, 1U), 0U));
    int3 _S8 = int3(uint3(_S4 + uint2(1U, 1U), 0U));
    float _S9 = f_0.x;
    return mix(mix(((hm_0).read(vec<uint,2>(((_S5)).xy), uint(((_S5)).z))).x, ((hm_0).read(vec<uint,2>(((_S6)).xy), uint(((_S6)).z))).x, _S9), mix(((hm_0).read(vec<uint,2>(((_S7)).xy), uint(((_S7)).z))).x, ((hm_0).read(vec<uint,2>(((_S8)).xy), uint(((_S8)).z))).x, _S9), f_0.y);
}

float3 groundNormal_0(float2 xz_1, float halfSize_1, float cell_1, texture2d<float, access::sample> hm_1)
{
    float2 _S10 = float2(cell_1, 0.0f);
    float2 _S11 = float2(0.0f, cell_1);
    return normalize(float3(groundHeight_0(xz_1 - _S10, halfSize_1, cell_1, hm_1) - groundHeight_0(xz_1 + _S10, halfSize_1, cell_1, hm_1), 2.0f * cell_1, groundHeight_0(xz_1 - _S11, halfSize_1, cell_1, hm_1) - groundHeight_0(xz_1 + _S11, halfSize_1, cell_1, hm_1)));
}

bool sphereInView_0(float3 center_0, float radius_0, matrix<float,int(4),int(4)>  m_0)
{
    array<float4, int(6)> _S12 = { { m_0[int(3)] + m_0[int(0)], m_0[int(3)] - m_0[int(0)], m_0[int(3)] + m_0[int(1)], m_0[int(3)] - m_0[int(1)], m_0[int(2)], m_0[int(3)] - m_0[int(2)] } };
    uint k_0 = 0U;
    for(;;)
    {
        if(k_0 < 6U)
        {
        }
        else
        {
            break;
        }
        float3 _S13 = _S12[k_0].xyz;
        if((dot(_S13, center_0) + _S12[k_0].w) < (- radius_0 * length(_S13)))
        {
            return false;
        }
        k_0 = k_0 + 1U;
    }
    return true;
}

uint atomicAdd_0(uint device* buffer_0, uint index_0, uint value_0)
{
    uint old_0 = atomic_fetch_add_explicit(((atomic_uint device*)(buffer_0+index_0)), value_0, memory_order_relaxed);
    return old_0;
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct GrassBlade_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct KernelContext_0
{
    float4 constant* layer_0;
    VegetationUniforms_natural_0 constant* u_0;
    texture2d<float, access::sample> heightMap_0;
    texture3d<float, access::sample> noise_0;
    sampler linearRepeat_0;
    uint device* grassArgs_0;
    uint constant* capacity_0;
    GrassBlade_natural_0 device* clumps_0;
};

[[kernel]] void grass_mesh_generate(uint3 gid_0 [[thread_position_in_grid]], float4 constant* layer_1 [[buffer(1)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], texture2d<float, access::sample> heightMap_1 [[texture(0)]], texture3d<float, access::sample> noise_1 [[texture(1)]], sampler linearRepeat_1 [[sampler(1)]], uint device* grassArgs_1 [[buffer(3)]], uint constant* capacity_1 [[buffer(4)]], GrassBlade_natural_0 device* clumps_1 [[buffer(2)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->layer_0 = layer_1;
    (&kernelContext_0)->u_0 = u_1;
    (&kernelContext_0)->heightMap_0 = heightMap_1;
    (&kernelContext_0)->noise_0 = noise_1;
    (&kernelContext_0)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_0)->grassArgs_0 = grassArgs_1;
    (&kernelContext_0)->capacity_0 = capacity_1;
    (&kernelContext_0)->clumps_0 = clumps_1;
    uint2 gid_1 = gid_0.xy;
    float4 _S14 = *layer_1;
    uint n_0 = uint((*layer_1).y);
    bool _S15;
    if((gid_1.x) >= n_0)
    {
        _S15 = true;
    }
    else
    {
        _S15 = (gid_1.y) >= n_0;
    }
    if(_S15)
    {
        return;
    }
    float2 _S16 = (&kernelContext_0)->u_0->cameraPosition_0.xyz.xz;
    float2 _S17 = float2(_S14.x) ;
    int2 wc_0 = int2(floor(_S16 / _S17)) + int2(gid_1) - int2(uint2((n_0 / 2U)) );
    float4 r_0 = hash4_0(wc_0, 4242U);
    float4 r2_0 = hash4_0(wc_0, 77U);
    float2 xz_2 = (float2(wc_0) + r_0.xy) * _S17;
    float d_0 = distance(xz_2, _S16);
    float halfSize_2 = (&kernelContext_0)->u_0->terrain_0.x;
    float cell_2 = (&kernelContext_0)->u_0->terrain_0.y;
    float _S18 = _S14.w;
    if(d_0 > _S18)
    {
        _S15 = true;
    }
    else
    {
        _S15 = any((abs(xz_2)) > (float2((halfSize_2 - 3.0f)) ));
    }
    if(_S15)
    {
        return;
    }
    float h_1 = groundHeight_0(xz_2, halfSize_2, cell_2, (&kernelContext_0)->heightMap_0);
    float slope_0 = 1.0f - groundNormal_0(xz_2, halfSize_2, cell_2, (&kernelContext_0)->heightMap_0).y;
    float water_0 = (&kernelContext_0)->u_0->sunDirection_0.w;
    float density_0 = (1.0f - smoothstep(0.15999999642372131f, 0.30000001192092896f, slope_0)) * (1.0f - smoothstep(125.0f, 150.0f, h_1)) * smoothstep(water_0 + 3.5f, water_0 + 6.0f, h_1) * (0.44999998807907104f + 0.55000001192092896f * smoothstep(0.60000002384185791f, 0.85000002384185791f, (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(40.0f) , 0.27000001072883606f)), level((0.0f)))).x));
    float _S19 = r_0.z;
    uint type_0;
    if(_S19 < (smoothstep(water_0 - 0.60000002384185791f, water_0 - 0.20000000298023224f, h_1) * (1.0f - smoothstep(water_0 + 1.5f, water_0 + 2.5f, h_1)) * (1.0f - smoothstep(0.11999999731779099f, 0.2199999988079071f, slope_0)) * smoothstep(0.55000001192092896f, 0.69999998807907104f, (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(22.0f) , 0.43000000715255737f)), level((0.0f)))).y) * 0.80000001192092896f))
    {
        type_0 = 8U;
    }
    else
    {
        if(_S19 < density_0)
        {
            float variation_0 = saturate(mix(r2_0.y, smoothstep(0.30000001192092896f, 0.80000001192092896f, (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(14.0f) , 0.61000001430511475f)), level((0.0f)))).y), 0.60000002384185791f));
            float flowerKind_0 = (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(70.0f) , 0.88999998569488525f)), level((0.0f)))).x;
            float _S20 = r2_0.w;
            if(_S20 < (smoothstep(0.60000002384185791f, 0.80000001192092896f, (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(35.0f) , 0.12999999523162842f)), level((0.0f)))).z) * 0.60000002384185791f))
            {
                _S15 = h_1 < 110.0f;
            }
            else
            {
                _S15 = false;
            }
            if(_S15)
            {
                if(flowerKind_0 < 0.44999998807907104f)
                {
                    type_0 = 5U;
                }
                else
                {
                    if(flowerKind_0 < 0.60000002384185791f)
                    {
                        type_0 = 6U;
                    }
                    else
                    {
                        type_0 = 7U;
                    }
                }
            }
            else
            {
                if(variation_0 > 0.72000002861022949f)
                {
                    if(_S20 < 0.60000002384185791f)
                    {
                        type_0 = 3U;
                    }
                    else
                    {
                        type_0 = 4U;
                    }
                }
                else
                {
                    if(_S20 < 0.44999998807907104f)
                    {
                        type_0 = 0U;
                    }
                    else
                    {
                        if(_S20 < 0.85000002384185791f)
                        {
                            type_0 = 1U;
                        }
                        else
                        {
                            type_0 = 2U;
                        }
                    }
                }
            }
        }
        else
        {
            return;
        }
    }
    float fade_0 = 1.0f - smoothstep(_S18 * 0.64999997615814209f, _S18, d_0);
    float _S21 = mix(0.60000002384185791f, 1.0499999523162842f, r_0.w);
    float _S22;
    if(type_0 == 8U)
    {
        _S22 = 1.0f;
    }
    else
    {
        _S22 = 0.69999998807907104f + 0.30000001192092896f * density_0;
    }
    float scale_0 = _S21 * _S22 * fade_0;
    if(scale_0 < 0.05000000074505806f)
    {
        return;
    }
    float3 root_0 = float3(xz_2.x, h_1 - 0.05000000074505806f, xz_2.y);
    if(!sphereInView_0(root_0 + float3(0.0f, 0.60000002384185791f, 0.0f) * float3(scale_0) , 2.7999999523162842f * scale_0, matrix<float,int(4),int(4)> ((&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(3)])))
    {
        return;
    }
    uint index_1 = atomicAdd_0((&kernelContext_0)->grassArgs_0, type_0 * 5U + 1U, 1U);
    uint _S23 = *(&kernelContext_0)->capacity_0;
    if(index_1 >= (*(&kernelContext_0)->capacity_0))
    {
        return;
    }
    float tint_0 = (((&kernelContext_0)->noise_0).sample(((&kernelContext_0)->linearRepeat_0), (float3(xz_2 / float2(14.0f) , 0.61000001430511475f)), level((0.0f)))).y;
    uint _S24 = type_0 * _S23 + index_1;
    ((&kernelContext_0)->clumps_0+_S24)->base_0 = packed_float4(float4(root_0, scale_0)) ;
    ((&kernelContext_0)->clumps_0+_S24)->shape_0 = packed_float4(float4(r2_0.x * 2.0f * 3.1415927410125732f, float(type_0), saturate(mix(r2_0.y, smoothstep(0.30000001192092896f, 0.80000001192092896f, tint_0), 0.60000002384185791f)), r2_0.z * 6.2800002098083496f)) ;
    return;
}
} // namespace grass_mesh_generate

namespace grass_mesh_vertex {
struct grass_mesh_vertex_Result_0
{
    float4 position_0 [[position]];
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float2 uv_0 [[user(_SLANG_ATTR_2)]];
    float t_0 [[user(_SLANG_ATTR_3)]];
    float variation_0 [[user(_SLANG_ATTR_4)]];
};

struct GrassBlade_natural_0
{
    packed_float4 base_0;
    packed_float4 shape_0;
};

struct MeshVertex_natural_0
{
    packed_float3 position_1;
    packed_float3 normal_1;
    packed_float2 uv_1;
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct KernelContext_0
{
    GrassBlade_natural_0 device* clumpsIn_0;
    MeshVertex_natural_0 device* vertices_0;
    VegetationUniforms_natural_0 constant* u_0;
    texture3d<float, access::sample> vertexNoise_0;
    sampler linearRepeat_0;
};

struct GrassMeshOut_0
{
    float4 position_2;
    float3 worldPos_1;
    float3 normal_2;
    float2 uv_2;
    float t_1;
    float variation_1;
};

[[vertex]] grass_mesh_vertex_Result_0 grass_mesh_vertex(uint vid_0 [[vertex_id]], uint iid_0 [[instance_id]], uint base_instance_0 [[base_instance]], GrassBlade_natural_0 device* clumpsIn_1 [[buffer(1)]], MeshVertex_natural_0 device* vertices_1 [[buffer(2)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], texture3d<float, access::sample> vertexNoise_1 [[texture(0)]], sampler linearRepeat_1 [[sampler(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->clumpsIn_0 = clumpsIn_1;
    (&kernelContext_0)->vertices_0 = vertices_1;
    (&kernelContext_0)->u_0 = u_1;
    (&kernelContext_0)->vertexNoise_0 = vertexNoise_1;
    (&kernelContext_0)->linearRepeat_0 = linearRepeat_1;
    GrassBlade_natural_0 c_0 = clumpsIn_1[iid_0 - base_instance_0];
    MeshVertex_natural_0 v_0 = vertices_1[vid_0];
    float4 _S1 = float4(c_0.base_0) ;
    float s_0 = _S1.w;
    float3 _S2 = float3(v_0.position_1) ;
    thread float3 local_0 = _S2;
    float3 _S3 = float3(v_0.normal_1) ;
    thread float3 normal_3 = _S3;
    float4 _S4 = float4(c_0.shape_0) ;
    float rot_0 = _S4.x;
    float _S5 = cos(rot_0);
    float _S6 = sin(rot_0);
    matrix<float,int(2),int(2)>  Rm_0 = matrix<float,int(2),int(2)> (float2(_S5, _S6), float2(- _S6, _S5));
    local_0.xz = (((Rm_0) * (_S2.xz)));
    normal_3.xz = (((Rm_0) * (_S3.xz)));
    float t_2 = saturate(local_0.y);
    float time_0 = u_1->cameraPosition_0.w;
    float2 windDir_0 = u_1->wind_0.xy;
    float3 root_0 = _S1.xyz;
    float2 _S7 = root_0.xz;
    float bend_0 = (0.10000000149011612f + ((0.5f + 0.5f * sin(time_0 * 1.7999999523162842f + _S4.w + dot(_S7 + local_0.xz, windDir_0) * 0.34999999403953552f)) * 0.30000001192092896f + saturate((((vertexNoise_1).sample((linearRepeat_1), (float3((_S7 - windDir_0 * float2(time_0)  * float2(4.0f) ) / float2(25.0f) , 0.5f)), level((0.0f)))).x - 0.60000002384185791f) * 3.0f)) * u_1->wind_0.z) * t_2 * t_2;
    float3 _S8 = float3(s_0) ;
    thread float3 p_0 = root_0 + local_0 * _S8 + float3(windDir_0.x, 0.0f, windDir_0.y) * float3(bend_0)  * float3(local_0.y)  * _S8 * float3(0.60000002384185791f) ;
    p_0.y = p_0.y - bend_0 * bend_0 * local_0.y * s_0 * 0.15000000596046448f;
    thread GrassMeshOut_0 o_0;
    (&o_0)->position_2 = (((float4(p_0, 1.0f)) * (matrix<float,int(4),int(4)> (u_1->viewProjection_0.data_0[int(0)][int(0)], u_1->viewProjection_0.data_0[int(1)][int(0)], u_1->viewProjection_0.data_0[int(2)][int(0)], u_1->viewProjection_0.data_0[int(3)][int(0)], u_1->viewProjection_0.data_0[int(0)][int(1)], u_1->viewProjection_0.data_0[int(1)][int(1)], u_1->viewProjection_0.data_0[int(2)][int(1)], u_1->viewProjection_0.data_0[int(3)][int(1)], u_1->viewProjection_0.data_0[int(0)][int(2)], u_1->viewProjection_0.data_0[int(1)][int(2)], u_1->viewProjection_0.data_0[int(2)][int(2)], u_1->viewProjection_0.data_0[int(3)][int(2)], u_1->viewProjection_0.data_0[int(0)][int(3)], u_1->viewProjection_0.data_0[int(1)][int(3)], u_1->viewProjection_0.data_0[int(2)][int(3)], u_1->viewProjection_0.data_0[int(3)][int(3)]))));
    (&o_0)->worldPos_1 = p_0;
    (&o_0)->normal_2 = normalize(normal_3 + float3(0.0f, 1.2000000476837158f, 0.0f));
    (&o_0)->uv_2 = float2(v_0.uv_1) ;
    (&o_0)->t_1 = t_2;
    (&o_0)->variation_1 = _S4.z;
    thread grass_mesh_vertex_Result_0 _S9;
    (&_S9)->position_0 = o_0.position_2;
    (&_S9)->worldPos_0 = o_0.worldPos_1;
    (&_S9)->normal_0 = o_0.normal_2;
    (&_S9)->uv_0 = o_0.uv_2;
    (&_S9)->t_0 = o_0.t_1;
    (&_S9)->variation_0 = o_0.variation_1;
    return _S9;
}
} // namespace grass_mesh_vertex

namespace grass_mesh_fragment {
struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct VegetationUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 terrain_0;
    float4 wind_0;
};

struct _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0
{
    array<_MatrixStorage_float4x4_ColMajornatural_0, int(3)> data_1;
};

struct ShadowUniforms_natural_0
{
    _Array_natural_matrixx3Cfloatx2C4x2C4x3E3_0 cascades_0;
    float4 splits_0;
    float4 texel_0;
};

struct KernelContext_0
{
    texture2d<float, access::sample> cards_0;
    sampler anisoClamp_0;
    VegetationUniforms_natural_0 constant* u_0;
    ShadowUniforms_natural_0 constant* shadows_0;
    sampler linearClamp_0;
    sampler shadowCompareSampler_0;
    sampler skySampler_0;
    texture2d<float, access::sample> cloudShadow_0;
    texture2d<float, access::sample> skyView_0;
    texture2d<float, access::sample> terrainLighting_0;
    texture2d_array<float, access::sample> shadowMap_0;
};

float cardAlpha_0(texture2d<float, access::sample> tex_0, float2 uv_0, float a_0, KernelContext_0 thread* kernelContext_0)
{
    return a_0 * (1.0f + clamp(tex_0.calculate_unclamped_lod(kernelContext_0->anisoClamp_0, uv_0), 0.0f, 3.0f) * 0.11999999731779099f);
}

float3 srgbToLinear_0(float3 c_0)
{
    return pow(c_0, float3(2.2000000476837158f) );
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_1)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_1->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float2 uv_1 [[user(_SLANG_ATTR_2)]];
    float t_1 [[user(_SLANG_ATTR_3)]];
    float variation_0 [[user(_SLANG_ATTR_4)]];
};

float objectShadow_0(float3 _S1, float3 _S2, float _S3, texture2d_array<float, access::sample> _S4, KernelContext_0 thread* kernelContext_2)
{
    float4 _S5 = kernelContext_2->shadows_0->splits_0;
    uint c_1;
    if(_S3 < (kernelContext_2->shadows_0->splits_0.x))
    {
        c_1 = 0U;
    }
    else
    {
        if(_S3 < (_S5.y))
        {
            c_1 = 1U;
        }
        else
        {
            c_1 = 2U;
        }
    }
    float _S6 = _S5.z;
    if(_S3 > _S6)
    {
        return 1.0f;
    }
    float4 lp_0 = (((float4(_S1 + _S2 * float3(kernelContext_2->shadows_0->texel_0[c_1])  * float3(1.5f) , 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(0)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(1)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(2)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(3)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(3)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(3)], (&kernelContext_2->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(3)]))));
    float2 uv_2 = float2(lp_0.x * 0.5f + 0.5f, 0.5f - lp_0.y * 0.5f);
    float z_0 = lp_0.z - 0.00039999998989515007f;
    thread uint mapW_0;
    thread uint mapH_0;
    thread uint mapLayers_0;
    (*((&mapW_0)) = (_S4).get_width(0)),(*((&mapH_0)) = (_S4).get_height(0)),(*((&mapLayers_0)) = (_S4).get_array_size());
    float2 ts_0 = float2(0.5f)  / float2(float(mapW_0), float(mapH_0));
    float _S7 = ts_0.x;
    float _S8 = - _S7;
    float _S9 = ts_0.y;
    float _S10 = - _S9;
    float _S11 = float(c_1);
    float3 _S12 = float3(uv_2 + float2(_S8, _S10), _S11);
    depth2d_array<float, access::sample> _S13;
    {
        auto _slang_ordinary_texture = _S4;
        _S13 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S14 = ((_S13).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S12)).xy, uint(((_S12)).z), (z_0), level((0.0f))));
    float3 _S15 = float3(uv_2 + float2(_S7, _S10), _S11);
    depth2d_array<float, access::sample> _S16;
    {
        auto _slang_ordinary_texture = _S4;
        _S16 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S17 = ((_S16).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S15)).xy, uint(((_S15)).z), (z_0), level((0.0f))));
    float _S18 = _S14 + _S17;
    float3 _S19 = float3(uv_2 + float2(_S8, _S9), _S11);
    depth2d_array<float, access::sample> _S20;
    {
        auto _slang_ordinary_texture = _S4;
        _S20 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S21 = ((_S20).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S19)).xy, uint(((_S19)).z), (z_0), level((0.0f))));
    float _S22 = _S18 + _S21;
    float3 _S23 = float3(uv_2 + float2(_S7, _S9), _S11);
    depth2d_array<float, access::sample> _S24;
    {
        auto _slang_ordinary_texture = _S4;
        _S24 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S25 = ((_S24).sample_compare((kernelContext_2->shadowCompareSampler_0), ((_S23)).xy, uint(((_S23)).z), (z_0), level((0.0f))));
    return mix(0.25f * (_S22 + _S25), 1.0f, smoothstep(_S6 * 0.80000001192092896f, _S6, _S3));
}

float3 shadeVegetation_0(float3 _S26, float3 _S27, float3 _S28, float _S29, float _S30, float _S31, float _S32, float _S33, texture2d<float, access::sample> _S34, texture2d<float, access::sample> _S35, texture2d<float, access::sample> _S36, texture2d_array<float, access::sample> _S37, KernelContext_0 thread* kernelContext_3)
{
    float3 L_0 = normalize(kernelContext_3->u_0->sunDirection_0.xyz);
    float3 toCamera_0 = kernelContext_3->u_0->cameraPosition_0.xyz - _S26;
    float dist_0 = length(toCamera_0);
    float3 V_0 = toCamera_0 / float3(dist_0) ;
    float2 _S38 = _S26.xz;
    float _S39 = _S26.y;
    float4 _S40 = kernelContext_3->u_0->terrain_0;
    float2 _S41 = float2(0.5f) ;
    float4 _S42 = kernelContext_3->u_0->sunColor_0;
    float _S43 = kernelContext_3->u_0->sunColor_0.w;
    float4 tl_0 = ((_S36).sample((kernelContext_3->linearClamp_0), (((_S38 + float2(kernelContext_3->u_0->terrain_0.x) ) / float2(kernelContext_3->u_0->terrain_0.y)  + _S41) / float2(float(textureSize_0(_S36).x)) ), level((0.0f))));
    float sun_0 = ((_S34).sample((kernelContext_3->linearClamp_0), ((_S38 - L_0.xz * float2((_S39 / L_0.y)) ) / float2((2.0f * kernelContext_3->u_0->terrain_0.z))  + _S41), level((0.0f)))).x * _S43 * saturate((_S39 - tl_0.x) / (1.0f + tl_0.y * 0.029999999329447746f) + 0.5f);
    float _S44 = objectShadow_0(_S26, _S27, dist_0, _S37, kernelContext_3);
    float sun_1 = sun_0 * mix(_S44, 1.0f, _S33);
    float ao_0 = tl_0.z * _S29;
    float _S45 = dot(_S27, L_0);
    float NdotL_0 = saturate((_S45 + _S31) / (1.0f + _S31));
    float highlight_0 = _S32 * pow(saturate(dot(_S27, normalize(L_0 + V_0))), 24.0f) * NdotL_0;
    float backlight_0 = _S30 * pow(saturate(dot(- V_0, L_0)), 3.0f);
    float through_0 = _S30 * 0.5f * saturate(- _S45);
    float3 _S46 = sampleSky_0(float3(0.0f, 1.0f, 0.0f), L_0, _S35, kernelContext_3);
    float3 _S47 = _S42.xyz;
    float3 _S48 = float3(3.1415927410125732f) ;
    float3 color_0 = _S28 / _S48 * (_S47 * float3((sun_1 * (NdotL_0 + backlight_0 + through_0) + _S30 * (0.059999998658895493f + 0.10000000149011612f * sun_1) * _S43))  + _S46 * _S48 * float3(ao_0)  * float3(_S40.w) ) + _S47 * float3(sun_1)  * float3(highlight_0) ;
    float3 _S49 = sampleSky_0(normalize(float3(- V_0.x, max(- V_0.y, 0.029999999329447746f), - V_0.z)), L_0, _S35, kernelContext_3);
    return mix(color_0, _S49, float3((1.0f - exp(- dist_0 * kernelContext_3->u_0->wind_0.w))) );
}

[[fragment]] pixelOutput_0 grass_mesh_fragment(pixelInput_0 _S50 [[stage_in]], bool front_0 [[front_facing]], float4 position_0 [[position]], texture2d<float, access::sample> cards_1 [[texture(5)]], sampler anisoClamp_1 [[sampler(5)]], VegetationUniforms_natural_0 constant* u_1 [[buffer(0)]], ShadowUniforms_natural_0 constant* shadows_1 [[buffer(1)]], sampler linearClamp_1 [[sampler(0)]], sampler shadowCompareSampler_1 [[sampler(3)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> cloudShadow_1 [[texture(0)]], texture2d<float, access::sample> skyView_2 [[texture(1)]], texture2d<float, access::sample> terrainLighting_1 [[texture(2)]], texture2d_array<float, access::sample> shadowMap_1 [[texture(4)]])
{
    thread KernelContext_0 kernelContext_4;
    (&kernelContext_4)->cards_0 = cards_1;
    (&kernelContext_4)->anisoClamp_0 = anisoClamp_1;
    (&kernelContext_4)->u_0 = u_1;
    (&kernelContext_4)->shadows_0 = shadows_1;
    (&kernelContext_4)->linearClamp_0 = linearClamp_1;
    (&kernelContext_4)->shadowCompareSampler_0 = shadowCompareSampler_1;
    (&kernelContext_4)->skySampler_0 = skySampler_1;
    (&kernelContext_4)->cloudShadow_0 = cloudShadow_1;
    (&kernelContext_4)->skyView_0 = skyView_2;
    (&kernelContext_4)->terrainLighting_0 = terrainLighting_1;
    (&kernelContext_4)->shadowMap_0 = shadowMap_1;
    float4 tex_1 = ((cards_1).sample((anisoClamp_1), (_S50.uv_1)));
    float _S51 = cardAlpha_0(cards_1, _S50.uv_1, tex_1.w, &kernelContext_4);
    if(_S51 < 0.40000000596046448f)
    {
        discard_fragment();
    }
    thread float3 n_0 = normalize(_S50.normal_0);
    if(!front_0)
    {
        n_0.xz = - n_0.xz;
    }
    float3 _S52 = shadeVegetation_0(_S50.worldPos_0, n_0, srgbToLinear_0(tex_1.xyz) * mix(float3(0.89999997615814209f, 1.0199999809265137f, 0.89999997615814209f), float3(1.0800000429153442f, 1.0f, 0.81999999284744263f), float3(_S50.variation_0) ), mix(0.34999999403953552f, 1.0f, saturate(_S50.t_1 * 1.5f)), 0.40000000596046448f, 0.0f, 0.05000000074505806f, 0.0f, (&kernelContext_4)->cloudShadow_0, (&kernelContext_4)->skyView_0, (&kernelContext_4)->terrainLighting_0, (&kernelContext_4)->shadowMap_0, &kernelContext_4);
    pixelOutput_0 _S53 = { float4(_S52, 1.0f) };
    return _S53;
}
} // namespace grass_mesh_fragment

namespace grass_mesh_shadow_fragment {
struct KernelContext_0
{
    texture2d<float, access::sample> shadowCards_0;
    sampler anisoClamp_0;
};

float cardAlpha_0(texture2d<float, access::sample> tex_0, float2 uv_0, float a_0, KernelContext_0 thread* kernelContext_0)
{
    return a_0 * (1.0f + clamp(tex_0.calculate_unclamped_lod(kernelContext_0->anisoClamp_0, uv_0), 0.0f, 3.0f) * 0.11999999731779099f);
}

struct pixelInput_0
{
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float2 uv_1 [[user(_SLANG_ATTR_2)]];
    float t_0 [[user(_SLANG_ATTR_3)]];
    float variation_0 [[user(_SLANG_ATTR_4)]];
};

[[fragment]] void grass_mesh_shadow_fragment(pixelInput_0 _S1 [[stage_in]], float4 position_0 [[position]], texture2d<float, access::sample> shadowCards_1 [[texture(0)]], sampler anisoClamp_1 [[sampler(5)]])
{
    thread KernelContext_0 kernelContext_1;
    (&kernelContext_1)->shadowCards_0 = shadowCards_1;
    (&kernelContext_1)->anisoClamp_0 = anisoClamp_1;
    float _S2 = cardAlpha_0(shadowCards_1, _S1.uv_1, ((shadowCards_1).sample((anisoClamp_1), (_S1.uv_1))).w, &kernelContext_1);
    if(_S2 < 0.40000000596046448f)
    {
        discard_fragment();
    }
    return;
}
} // namespace grass_mesh_shadow_fragment
