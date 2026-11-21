// Generated from Shaders/Terrain.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace terrain_lighting {
uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float heightAt_0(texture2d<float, access::sample> hm_0, float2 g_0)
{
    float2 _S1 = clamp(g_0, float2(0.0f) , float2((float(textureSize_0(hm_0).x - 1U) - 0.0010000000474974513f)) );
    float2 _S2 = floor(_S1);
    uint2 _S3 = uint2(_S2);
    float2 f_0 = _S1 - _S2;
    int3 _S4 = int3(uint3(_S3, 0U));
    int3 _S5 = int3(uint3(_S3 + uint2(1U, 0U), 0U));
    int3 _S6 = int3(uint3(_S3 + uint2(0U, 1U), 0U));
    int3 _S7 = int3(uint3(_S3 + uint2(1U, 1U), 0U));
    float _S8 = f_0.x;
    return mix(mix(((hm_0).read(vec<uint,2>(((_S4)).xy), uint(((_S4)).z))).x, ((hm_0).read(vec<uint,2>(((_S5)).xy), uint(((_S5)).z))).x, _S8), mix(((hm_0).read(vec<uint,2>(((_S6)).xy), uint(((_S6)).z))).x, ((hm_0).read(vec<uint,2>(((_S7)).xy), uint(((_S7)).z))).x, _S8), f_0.y);
}

struct KernelContext_0
{
    uint4 constant* job_0;
    texture2d<float, access::sample> heightMap_0;
    float4 constant* sun_0;
    texture2d<float, access::sample> previous_0;
    texture2d<float, access::write> lightingOut_0;
};

[[kernel]] void terrain_lighting(uint3 tid_0 [[thread_position_in_grid]], uint4 constant* job_1 [[buffer(1)]], texture2d<float, access::sample> heightMap_1 [[texture(0)]], float4 constant* sun_1 [[buffer(0)]], texture2d<float, access::sample> previous_1 [[texture(2)]], texture2d<float, access::write> lightingOut_1 [[texture(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->job_0 = job_1;
    (&kernelContext_0)->heightMap_0 = heightMap_1;
    (&kernelContext_0)->sun_0 = sun_1;
    (&kernelContext_0)->previous_0 = previous_1;
    (&kernelContext_0)->lightingOut_0 = lightingOut_1;
    uint2 tid_1 = tid_0.xy;
    uint _S9 = tid_1.x;
    uint4 _S10 = *job_1;
    uint _S11 = tid_1.y + (*job_1).x;
    uint2 gid_0 = uint2(_S9, _S11);
    uint n_0 = textureSize_0(heightMap_1).x;
    bool _S12;
    if(_S9 >= n_0)
    {
        _S12 = true;
    }
    else
    {
        _S12 = _S11 >= n_0;
    }
    if(_S12)
    {
        return;
    }
    float _S13 = (*(&kernelContext_0)->sun_0).w;
    float2 _S14 = float2(gid_0);
    int3 _S15 = int3(uint3(gid_0, 0U));
    float _S16 = (((&kernelContext_0)->heightMap_0).read(vec<uint,2>(((_S15)).xy), uint(((_S15)).z))).x;
    float3 L_0 = normalize((*(&kernelContext_0)->sun_0).xyz);
    float2 _S17 = L_0.xz;
    float horizontal_0 = length(_S17);
    float shadowHeight_0;
    float occluder_0;
    float visibleSky_0;
    int d_0;
    if(horizontal_0 > 9.9999997473787516e-05f)
    {
        float2 _S18 = _S17 / float2(horizontal_0) ;
        float _S19 = L_0.y / horizontal_0;
        shadowHeight_0 = -10000.0f;
        occluder_0 = 0.0f;
        d_0 = int(0);
        visibleSky_0 = 1.0f;
        for(;;)
        {
            if(d_0 < int(96))
            {
            }
            else
            {
                break;
            }
            float2 q_0 = _S14 + _S18 * float2((visibleSky_0 / _S13)) ;
            if(any(q_0 < (float2(0.0f) )))
            {
                _S12 = true;
            }
            else
            {
                _S12 = any(q_0 > (float2(float(n_0 - 1U)) ));
            }
            if(_S12)
            {
                break;
            }
            float needed_0 = heightAt_0((&kernelContext_0)->heightMap_0, q_0) - visibleSky_0 * _S19;
            if(needed_0 > shadowHeight_0)
            {
                shadowHeight_0 = needed_0;
                occluder_0 = visibleSky_0;
            }
            float t_1 = visibleSky_0 + max(1.0f, visibleSky_0 * 0.059999998658895493f);
            d_0 = d_0 + int(1);
            visibleSky_0 = t_1;
        }
    }
    else
    {
        shadowHeight_0 = -10000.0f;
        occluder_0 = 0.0f;
    }
    if((_S10.y) == 0U)
    {
        (&kernelContext_0)->lightingOut_0.write(float4(shadowHeight_0, occluder_0, (((&kernelContext_0)->previous_0).read(vec<uint,2>(((_S15)).xy), uint(((_S15)).z))).z, 1.0f),gid_0);
        return;
    }
    d_0 = int(0);
    visibleSky_0 = 0.0f;
    for(;;)
    {
        if(d_0 < int(16))
        {
        }
        else
        {
            break;
        }
        float a_0 = (float(d_0) + 0.5f) * 0.39269909262657166f;
        float2 _S20 = float2(cos(a_0), sin(a_0));
        float maxSlope_0 = 0.0f;
        int s_0 = int(0);
        float r_0 = 2.0f;
        for(;;)
        {
            if(s_0 < int(10))
            {
            }
            else
            {
                break;
            }
            float _S21 = max(maxSlope_0, (heightAt_0((&kernelContext_0)->heightMap_0, _S14 + _S20 * float2((r_0 / _S13)) ) - _S16) / r_0);
            float r_1 = r_0 * 1.5f;
            int _S22 = s_0 + int(1);
            maxSlope_0 = _S21;
            s_0 = _S22;
            r_0 = r_1;
        }
        float visibleSky_1 = visibleSky_0 + (1.0f - maxSlope_0 / sqrt(1.0f + maxSlope_0 * maxSlope_0));
        d_0 = d_0 + int(1);
        visibleSky_0 = visibleSky_1;
    }
    (&kernelContext_0)->lightingOut_0.write(float4(shadowHeight_0, occluder_0, visibleSky_0 / 16.0f, 1.0f),gid_0);
    return;
}
} // namespace terrain_lighting

namespace generate_heightmap {
uint2 textureSize_0(texture2d<float, access::write> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float2 gradient_0(int2 cell_0)
{
    uint2 q_0 = (as_type<uint2>((cell_0))) * uint2(1597334673U, 3812015801U);
    float angle_0 = float(((q_0.x) ^ (q_0.y)) * 1597334673U) * 1.46291811997656396e-09f;
    return float2(cos(angle_0), sin(angle_0));
}

float gradientNoise_0(float2 p_0)
{
    float2 i_0 = floor(p_0);
    float2 f_0 = p_0 - i_0;
    float2 u_0 = f_0 * f_0 * f_0 * (f_0 * (f_0 * float2(6.0f)  - float2(15.0f) ) + float2(10.0f) );
    int2 _S1 = int2(i_0);
    float _S2 = u_0.x;
    return mix(mix(dot(gradient_0(_S1), f_0), dot(gradient_0(_S1 + int2(int(1), int(0))), f_0 - float2(1.0f, 0.0f)), _S2), mix(dot(gradient_0(_S1 + int2(int(0), int(1))), f_0 - float2(0.0f, 1.0f)), dot(gradient_0(_S1 + int2(int(1), int(1))), f_0 - float2(1.0f, 1.0f)), _S2), u_0.y);
}

float fbm_0(float2 p_1, int octaves_0)
{
    float2 _S3 = p_1;
    int i_1 = int(0);
    float amp_0 = 0.5f;
    float sum_0 = 0.0f;
    for(;;)
    {
        if(i_1 < octaves_0)
        {
        }
        else
        {
            break;
        }
        float sum_1 = sum_0 + amp_0 * gradientNoise_0(_S3);
        float2 _S4 = (((matrix<float,int(2),int(2)> (float2(0.80000001192092896f, 0.60000002384185791f), float2(-0.60000002384185791f, 0.80000001192092896f))) * (_S3))) * float2(2.0f)  + float2(13.699999809265137f, 7.3000001907348633f);
        float amp_1 = amp_0 * 0.5f;
        int _S5 = i_1 + int(1);
        _S3 = _S4;
        i_1 = _S5;
        amp_0 = amp_1;
        sum_0 = sum_1;
    }
    return sum_0;
}

float ridged_0(float2 p_2, int octaves_1)
{
    float2 _S6 = p_2;
    float prev_0 = 1.0f;
    int i_2 = int(0);
    float amp_2 = 0.5f;
    float sum_2 = 0.0f;
    for(;;)
    {
        if(i_2 < octaves_1)
        {
        }
        else
        {
            break;
        }
        float n_0 = 1.0f - abs(gradientNoise_0(_S6));
        float n_1 = n_0 * n_0;
        float sum_3 = sum_2 + n_1 * amp_2 * prev_0;
        float2 _S7 = (((matrix<float,int(2),int(2)> (float2(0.80000001192092896f, 0.60000002384185791f), float2(-0.60000002384185791f, 0.80000001192092896f))) * (_S6))) * float2(2.0f)  + float2(5.0999999046325684f, 19.299999237060547f);
        float amp_3 = amp_2 * 0.5f;
        int _S8 = i_2 + int(1);
        _S6 = _S7;
        prev_0 = n_1;
        i_2 = _S8;
        amp_2 = amp_3;
        sum_2 = sum_3;
    }
    return sum_2;
}

float terrainHeight_0(float2 xz_0)
{
    float2 p_3 = xz_0 * float2(0.0024999999441206455f) ;
    return 30.0f + fbm_0(p_3, int(6)) * 70.0f + ridged_0(p_3 * float2(1.5f) , int(6)) * smoothstep(0.0f, 0.34999999403953552f, fbm_0(p_3 * float2(0.5f)  + float2(31.399999618530273f, 47.200000762939453f), int(3))) * 300.0f;
}

struct KernelContext_0
{
    texture2d<float, access::write> heightOut_0;
    float2 constant* layout_0;
};

[[kernel]] void generate_heightmap(uint3 gid_0 [[thread_position_in_grid]], texture2d<float, access::write> heightOut_1 [[texture(0)]], float2 constant* layout_1 [[buffer(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->heightOut_0 = heightOut_1;
    (&kernelContext_0)->layout_0 = layout_1;
    uint2 gid_1 = gid_0.xy;
    uint2 size_0 = textureSize_0(heightOut_1);
    bool _S9;
    if((gid_1.x) >= (size_0.x))
    {
        _S9 = true;
    }
    else
    {
        _S9 = (gid_1.y) >= (size_0.y);
    }
    if(_S9)
    {
        return;
    }
    (&kernelContext_0)->heightOut_0.write(float4(terrainHeight_0(float2(gid_1) * float2((*(&kernelContext_0)->layout_0).x)  - float2((*(&kernelContext_0)->layout_0).y) )) ,gid_1);
    return;
}
} // namespace generate_heightmap

namespace terrain_vertex {
struct terrain_vertex_Result_0
{
    float4 position_0 [[position]];
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float height_0 [[user(_SLANG_ATTR_2)]];
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct TerrainUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 lightDirection_0;
    float4 params_0;
    float4 sunColor_0;
    float4 weather_0;
    float4 flash_0;
};

struct KernelContext_0
{
    TerrainUniforms_natural_0 constant* u_0;
    texture2d<float, access::sample> heightMap_0;
};

struct TerrainOut_0
{
    float4 position_1;
    float3 worldPos_1;
    float3 normal_1;
    float height_1;
};

[[vertex]] terrain_vertex_Result_0 terrain_vertex(uint vid_0 [[vertex_id]], TerrainUniforms_natural_0 constant* u_1 [[buffer(1)]], texture2d<float, access::sample> heightMap_1 [[texture(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->u_0 = u_1;
    (&kernelContext_0)->heightMap_0 = heightMap_1;
    uint side_0 = uint(u_1->params_0.x);
    float cell_0 = u_1->params_0.y;
    uint _S1 = vid_0 % side_0;
    uint _S2 = vid_0 / side_0;
    uint last_0 = side_0 - 1U;
    int3 _S3 = int3(uint3(uint2(_S1, _S2), 0U));
    float h_0 = (((&kernelContext_0)->heightMap_0).read(vec<uint,2>(((_S3)).xy), uint(((_S3)).z))).x;
    int3 _S4 = int3(uint3(uint2(uint(max(int(_S1) - int(1), int(0))), _S2), 0U));
    int3 _S5 = int3(uint3(uint2(min(_S1 + 1U, last_0), _S2), 0U));
    int3 _S6 = int3(uint3(uint2(_S1, uint(max(int(_S2) - int(1), int(0)))), 0U));
    int3 _S7 = int3(uint3(uint2(_S1, min(_S2 + 1U, last_0)), 0U));
    float3 normal_2 = normalize(float3((((&kernelContext_0)->heightMap_0).read(vec<uint,2>(((_S4)).xy), uint(((_S4)).z))).x - (((&kernelContext_0)->heightMap_0).read(vec<uint,2>(((_S5)).xy), uint(((_S5)).z))).x, 2.0f * cell_0, (((&kernelContext_0)->heightMap_0).read(vec<uint,2>(((_S6)).xy), uint(((_S6)).z))).x - (((&kernelContext_0)->heightMap_0).read(vec<uint,2>(((_S7)).xy), uint(((_S7)).z))).x));
    float halfSize_0 = float(last_0) * cell_0 * 0.5f;
    float3 world_0 = float3(float(_S1) * cell_0 - halfSize_0, h_0, float(_S2) * cell_0 - halfSize_0);
    thread TerrainOut_0 o_0;
    (&o_0)->position_1 = (((float4(world_0, 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->u_0->viewProjection_0.data_0[int(3)][int(3)]))));
    (&o_0)->worldPos_1 = world_0;
    (&o_0)->normal_1 = normal_2;
    (&o_0)->height_1 = h_0;
    thread terrain_vertex_Result_0 _S8;
    (&_S8)->position_0 = o_0.position_1;
    (&_S8)->worldPos_0 = o_0.worldPos_1;
    (&_S8)->normal_0 = o_0.normal_1;
    (&_S8)->height_0 = o_0.height_1;
    return _S8;
}
} // namespace terrain_vertex

namespace terrain_fragment {
constant array<float, int(6)> roughnessBias_0 = { { 0.60000002384185791f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f } };
constant array<float, int(6)> materialScale_0 = { { 3.0f, 8.0f, 3.0f, 3.5f, 5.0f, 3.0f } };
struct Material_0
{
    float3 albedo_0;
    float2 bump_0;
    float roughness_0;
    float height_0;
};

Material_0 makeMaterial_0(float3 albedo_1, float2 bump_1, float roughness_1, float height_1)
{
    thread Material_0 m_0;
    (&m_0)->albedo_0 = albedo_1;
    (&m_0)->bump_0 = bump_1;
    (&m_0)->roughness_0 = roughness_1;
    (&m_0)->height_0 = height_1;
    return m_0;
}

float3 srgbToLinear_0(float3 c_0)
{
    return pow(c_0, float3(2.2000000476837158f) );
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct TerrainUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    float4 cameraPosition_0;
    float4 lightDirection_0;
    float4 params_0;
    float4 sunColor_0;
    float4 weather_0;
    float4 flash_0;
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
    TerrainUniforms_natural_0 constant* u_0;
    texture3d<float, access::sample> noise_0;
    sampler linearRepeat_0;
    sampler anisoRepeat_0;
    texture2d_array<float, access::sample> materialAlbedo_0;
    texture2d_array<float, access::sample> materialSurface_0;
    texture2d<float, access::sample> cloudShadow_0;
    sampler linearClamp_0;
    texture2d<float, access::sample> terrainLighting_0;
    ShadowUniforms_natural_0 constant* shadows_0;
    sampler shadowCompareSampler_0;
    texture2d_array<float, access::sample> shadowMap_0;
    sampler skySampler_0;
    texture2d<float, access::sample> skyView_0;
};

Material_0 readMaterial_0(texture2d_array<float, access::sample> albedoTex_0, texture2d_array<float, access::sample> surfaceTex_0, float2 uv_0, uint layer_0, KernelContext_0 thread* kernelContext_0)
{
    float3 _S1 = float3(uv_0, float(layer_0));
    float4 a_0 = ((albedoTex_0).sample((kernelContext_0->anisoRepeat_0), ((_S1)).xy, uint(((_S1)).z)));
    float4 s_0 = ((surfaceTex_0).sample((kernelContext_0->anisoRepeat_0), ((_S1)).xy, uint(((_S1)).z)));
    thread Material_0 m_1;
    (&m_1)->albedo_0 = srgbToLinear_0(a_0.xyz) * float3(mix(1.0f, a_0.w, 0.69999998807907104f)) ;
    (&m_1)->bump_0 = s_0.xy * float2(2.0f)  - float2(1.0f) ;
    (&m_1)->roughness_0 = mix(s_0.z, 1.0f, roughnessBias_0[layer_0]);
    (&m_1)->height_0 = s_0.w;
    return m_1;
}

struct Triplanar_0
{
    Material_0 m_2;
    float3 bump3_0;
};

Triplanar_0 triplanarMaterial_0(texture2d_array<float, access::sample> albedoTex_1, texture2d_array<float, access::sample> surfaceTex_1, float3 p_0, float3 n_0, uint layer_1, KernelContext_0 thread* kernelContext_1)
{
    float3 w_0 = pow(abs(n_0), float3(4.0f) );
    float3 w_1 = w_0 / float3((w_0.x + w_0.y + w_0.z)) ;
    float2 _S2 = float2(materialScale_0[layer_1]) ;
    Material_0 _S3 = readMaterial_0(albedoTex_1, surfaceTex_1, p_0.zy / _S2, layer_1, kernelContext_1);
    Material_0 _S4 = readMaterial_0(albedoTex_1, surfaceTex_1, p_0.xz / _S2, layer_1, kernelContext_1);
    Material_0 _S5 = readMaterial_0(albedoTex_1, surfaceTex_1, p_0.xy / _S2, layer_1, kernelContext_1);
    thread Triplanar_0 t_0;
    float _S6 = w_1.x;
    float3 _S7 = float3(_S6) ;
    float _S8 = w_1.y;
    float3 _S9 = float3(_S8) ;
    float _S10 = w_1.z;
    float3 _S11 = float3(_S10) ;
    (&(&t_0)->m_2)->albedo_0 = _S3.albedo_0 * _S7 + _S4.albedo_0 * _S9 + _S5.albedo_0 * _S11;
    (&(&t_0)->m_2)->roughness_0 = _S3.roughness_0 * _S6 + _S4.roughness_0 * _S8 + _S5.roughness_0 * _S10;
    (&(&t_0)->m_2)->height_0 = _S3.height_0 * _S6 + _S4.height_0 * _S8 + _S5.height_0 * _S10;
    (&(&t_0)->m_2)->bump_0 = float2(0.0f) ;
    (&t_0)->bump3_0 = float3(0.0f, _S3.bump_0.y, _S3.bump_0.x) * _S7 + float3(_S4.bump_0.x, 0.0f, _S4.bump_0.y) * _S9 + float3(_S5.bump_0.x, _S5.bump_0.y, 0.0f) * _S11;
    return t_0;
}

Material_0 Material_x24init_0(float3 albedo_2, float2 bump_2, float roughness_2, float height_2)
{
    thread Material_0 _S12;
    (&_S12)->albedo_0 = albedo_2;
    (&_S12)->bump_0 = bump_2;
    (&_S12)->roughness_0 = roughness_2;
    (&_S12)->height_0 = height_2;
    return _S12;
}

Material_0 mixMaterial_0(const Material_0 thread* a_1, const Material_0 thread* b_0, float t_1)
{
    thread Material_0 m_3;
    (&m_3)->albedo_0 = mix(a_1->albedo_0, b_0->albedo_0, float3(t_1) );
    (&m_3)->bump_0 = mix(a_1->bump_0, b_0->bump_0, float2(t_1) );
    (&m_3)->roughness_0 = mix(a_1->roughness_0, b_0->roughness_0, t_1);
    (&m_3)->height_0 = mix(a_1->height_0, b_0->height_0, t_1);
    return m_3;
}

Material_0 untiledMaterial_0(texture2d_array<float, access::sample> albedoTex_2, texture2d_array<float, access::sample> surfaceTex_2, float2 xz_0, uint layer_2, float blend_0, KernelContext_0 thread* kernelContext_2)
{
    Material_0 _S13 = Material_x24init_0(float3(0.0f) , float2(0.0f) , 0.0f, 0.0f);
    thread Material_0 b_1 = _S13;
    Material_0 a_2;
    if(blend_0 < 0.99000000953674316f)
    {
        Material_0 _S14 = readMaterial_0(albedoTex_2, surfaceTex_2, xz_0 / float2(materialScale_0[layer_2]) , layer_2, kernelContext_2);
        a_2 = _S14;
    }
    else
    {
        a_2 = _S13;
    }
    if(blend_0 > 0.0099999997764825821f)
    {
        float _S15 = xz_0.x;
        float _S16 = xz_0.y;
        Material_0 _S17 = readMaterial_0(albedoTex_2, surfaceTex_2, float2(_S15 * 0.80000001192092896f - _S16 * 0.60000002384185791f, _S15 * 0.60000002384185791f + _S16 * 0.80000001192092896f) / float2((materialScale_0[layer_2] * 2.369999885559082f))  + float2(0.31000000238418579f) , layer_2, kernelContext_2);
        b_1 = _S17;
        (&b_1)->bump_0 = float2((&b_1)->bump_0.x * 0.80000001192092896f + (&b_1)->bump_0.y * 0.60000002384185791f, - (&b_1)->bump_0.x * 0.60000002384185791f + (&b_1)->bump_0.y * 0.80000001192092896f);
    }
    if(blend_0 <= 0.0099999997764825821f)
    {
        return a_2;
    }
    if(blend_0 >= 0.99000000953674316f)
    {
        return b_1;
    }
    thread Material_0 _S18 = a_2;
    thread Material_0 _S19 = b_1;
    Material_0 _S20 = mixMaterial_0(&_S18, &_S19, blend_0);
    return _S20;
}

float forestDensity_0(float h_0, float slope_0, float water_0, float2 xz_1, texture3d<float, access::sample> noise_1, KernelContext_0 thread* kernelContext_3)
{
    return smoothstep(35.0f, 60.0f, h_0) * (1.0f - smoothstep(100.0f, 125.0f, h_0)) * (1.0f - smoothstep(0.11999999731779099f, 0.25f, slope_0)) * smoothstep(water_0 + 5.0f, water_0 + 9.0f, h_0) * smoothstep(0.34999999403953552f, 0.55000001192092896f, saturate((((noise_1).sample((kernelContext_3->linearRepeat_0), (float3(xz_1 / float2(180.0f) , 0.82999998331069946f)), level((0.0f)))).x - 0.62000000476837158f) / 0.33000001311302185f));
}

uint2 textureSize_0(texture2d<float, access::sample> t_2)
{
    thread uint w_2;
    thread uint h_1;
    (*((&w_2)) = (t_2).get_width(0)),(*((&h_1)) = (t_2).get_height(0));
    return uint2(w_2, h_1);
}

float terrainSunVisibility_0(float3 p_1, float halfSize_0, float cell_0, texture2d<float, access::sample> lighting_0, KernelContext_0 thread* kernelContext_4)
{
    float2 uv_1 = ((p_1.xz + float2(halfSize_0) ) / float2(cell_0)  + float2(0.5f) ) / float2(float(textureSize_0(lighting_0).x)) ;
    bool _S21;
    if(any(uv_1 < (float2(0.0f) )))
    {
        _S21 = true;
    }
    else
    {
        _S21 = any(uv_1 > (float2(1.0f) ));
    }
    if(_S21)
    {
        return 1.0f;
    }
    float2 sh_0 = ((lighting_0).sample((kernelContext_4->linearClamp_0), (uv_1), level((0.0f)))).xy;
    return saturate((p_1.y - sh_0.x) / (1.0f + sh_0.y * 0.029999999329447746f) + 0.5f);
}

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_5)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_5->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

float3 specularGGX_0(float3 n_1, float3 v_0, float3 l_0, float roughness_3, float3 F0_0)
{
    float3 h_2 = normalize(v_0 + l_0);
    float NdotH_0 = saturate(dot(n_1, h_2));
    float _S22 = max(dot(n_1, v_0), 0.0010000000474974513f);
    float NdotL_0 = saturate(dot(n_1, l_0));
    float a_3 = roughness_3 * roughness_3;
    float a2_0 = a_3 * a_3;
    float d_0 = NdotH_0 * NdotH_0 * (a2_0 - 1.0f) + 1.0f;
    float _S23 = roughness_3 + 1.0f;
    float k_0 = _S23 * _S23 / 8.0f;
    float _S24 = 1.0f - k_0;
    return float3((a2_0 / (3.1415927410125732f * d_0 * d_0) * (_S22 / (_S22 * _S24 + k_0) * NdotL_0 / (NdotL_0 * _S24 + k_0))))  * (F0_0 + (float3(1.0f)  - F0_0) * float3(pow(1.0f - saturate(dot(v_0, h_2)), 5.0f)) ) / float3((4.0f * _S22)) ;
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float3 worldPos_0 [[user(_SLANG_ATTR)]];
    float3 normal_0 [[user(_SLANG_ATTR_1)]];
    float height_3 [[user(_SLANG_ATTR_2)]];
};

float objectShadow_0(float3 _S25, float3 _S26, float _S27, texture2d_array<float, access::sample> _S28, KernelContext_0 thread* kernelContext_6)
{
    float4 _S29 = kernelContext_6->shadows_0->splits_0;
    uint c_1;
    if(_S27 < (kernelContext_6->shadows_0->splits_0.x))
    {
        c_1 = 0U;
    }
    else
    {
        if(_S27 < (_S29.y))
        {
            c_1 = 1U;
        }
        else
        {
            c_1 = 2U;
        }
    }
    float _S30 = _S29.z;
    if(_S27 > _S30)
    {
        return 1.0f;
    }
    float4 lp_0 = (((float4(_S25 + _S26 * float3(kernelContext_6->shadows_0->texel_0[c_1])  * float3(1.5f) , 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(0)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(0)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(0)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(0)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(1)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(1)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(1)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(1)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(2)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(2)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(2)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(2)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(3)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(3)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(3)], (&kernelContext_6->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(3)]))));
    float2 uv_2 = float2(lp_0.x * 0.5f + 0.5f, 0.5f - lp_0.y * 0.5f);
    float z_0 = lp_0.z - 0.00039999998989515007f;
    thread uint mapW_0;
    thread uint mapH_0;
    thread uint mapLayers_0;
    (*((&mapW_0)) = (_S28).get_width(0)),(*((&mapH_0)) = (_S28).get_height(0)),(*((&mapLayers_0)) = (_S28).get_array_size());
    float2 ts_0 = float2(0.5f)  / float2(float(mapW_0), float(mapH_0));
    float _S31 = ts_0.x;
    float _S32 = - _S31;
    float _S33 = ts_0.y;
    float _S34 = - _S33;
    float _S35 = float(c_1);
    float3 _S36 = float3(uv_2 + float2(_S32, _S34), _S35);
    depth2d_array<float, access::sample> _S37;
    {
        auto _slang_ordinary_texture = _S28;
        _S37 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S38 = ((_S37).sample_compare((kernelContext_6->shadowCompareSampler_0), ((_S36)).xy, uint(((_S36)).z), (z_0), level((0.0f))));
    float3 _S39 = float3(uv_2 + float2(_S31, _S34), _S35);
    depth2d_array<float, access::sample> _S40;
    {
        auto _slang_ordinary_texture = _S28;
        _S40 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S41 = ((_S40).sample_compare((kernelContext_6->shadowCompareSampler_0), ((_S39)).xy, uint(((_S39)).z), (z_0), level((0.0f))));
    float _S42 = _S38 + _S41;
    float3 _S43 = float3(uv_2 + float2(_S32, _S33), _S35);
    depth2d_array<float, access::sample> _S44;
    {
        auto _slang_ordinary_texture = _S28;
        _S44 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S45 = ((_S44).sample_compare((kernelContext_6->shadowCompareSampler_0), ((_S43)).xy, uint(((_S43)).z), (z_0), level((0.0f))));
    float _S46 = _S42 + _S45;
    float3 _S47 = float3(uv_2 + float2(_S31, _S33), _S35);
    depth2d_array<float, access::sample> _S48;
    {
        auto _slang_ordinary_texture = _S28;
        _S48 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S49 = ((_S48).sample_compare((kernelContext_6->shadowCompareSampler_0), ((_S47)).xy, uint(((_S47)).z), (z_0), level((0.0f))));
    return mix(0.25f * (_S46 + _S49), 1.0f, smoothstep(_S30 * 0.80000001192092896f, _S30, _S27));
}

[[fragment]] pixelOutput_0 terrain_fragment(pixelInput_0 _S50 [[stage_in]], float4 position_0 [[position]], TerrainUniforms_natural_0 constant* u_1 [[buffer(1)]], texture3d<float, access::sample> noise_2 [[texture(5)]], sampler linearRepeat_1 [[sampler(1)]], sampler anisoRepeat_1 [[sampler(4)]], texture2d_array<float, access::sample> materialAlbedo_1 [[texture(3)]], texture2d_array<float, access::sample> materialSurface_1 [[texture(4)]], texture2d<float, access::sample> cloudShadow_1 [[texture(0)]], sampler linearClamp_1 [[sampler(0)]], texture2d<float, access::sample> terrainLighting_1 [[texture(2)]], ShadowUniforms_natural_0 constant* shadows_1 [[buffer(2)]], sampler shadowCompareSampler_1 [[sampler(3)]], texture2d_array<float, access::sample> shadowMap_1 [[texture(6)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> skyView_2 [[texture(1)]])
{
    float3 rockBump_0;
    float roughness_4;
    thread KernelContext_0 kernelContext_7;
    (&kernelContext_7)->u_0 = u_1;
    (&kernelContext_7)->noise_0 = noise_2;
    (&kernelContext_7)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_7)->anisoRepeat_0 = anisoRepeat_1;
    (&kernelContext_7)->materialAlbedo_0 = materialAlbedo_1;
    (&kernelContext_7)->materialSurface_0 = materialSurface_1;
    (&kernelContext_7)->cloudShadow_0 = cloudShadow_1;
    (&kernelContext_7)->linearClamp_0 = linearClamp_1;
    (&kernelContext_7)->terrainLighting_0 = terrainLighting_1;
    (&kernelContext_7)->shadows_0 = shadows_1;
    (&kernelContext_7)->shadowCompareSampler_0 = shadowCompareSampler_1;
    (&kernelContext_7)->shadowMap_0 = shadowMap_1;
    (&kernelContext_7)->skySampler_0 = skySampler_1;
    (&kernelContext_7)->skyView_0 = skyView_2;
    float water_1 = u_1->params_0.z;
    float3 n_2 = normalize(_S50.normal_0);
    float slope_1 = 1.0f - n_2.y;
    float3 L_0 = normalize(u_1->lightDirection_0.xyz);
    float3 toCamera_0 = u_1->cameraPosition_0.xyz - _S50.worldPos_0;
    float dist_0 = length(toCamera_0);
    float3 V_0 = toCamera_0 / float3(dist_0) ;
    float wetness_0 = u_1->weather_0.x;
    float2 _S51 = _S50.worldPos_0.xz;
    float macro_0 = ((noise_2).sample((linearRepeat_1), (float3(_S51 / float2(230.0f) , 0.37000000476837158f)), level((0.0f)))).x;
    float macro2_0 = ((noise_2).sample((linearRepeat_1), (float3(_S51 / float2(61.0f) , 0.70999997854232788f)), level((0.0f)))).x;
    float _S52 = smoothstep(0.55000001192092896f, 0.85000002384185791f, macro2_0);
    bool _S53 = (_S50.height_3) < (water_1 - 1.5f);
    float wRock_0 = smoothstep(0.18000000715255737f, 0.33000001311302185f, slope_1 + (macro_0 - 0.75f) * 0.15000000596046448f);
    float wSnow_0 = smoothstep(130.0f, 155.0f, _S50.height_3) * (1.0f - smoothstep(0.34999999403953552f, 0.5f, slope_1));
    float wSand_0 = 1.0f - smoothstep(water_1 + 1.0f, water_1 + 4.0f, _S50.height_3 + (macro2_0 - 0.75f) * 3.0f);
    float _S54 = smoothstep(water_1 - 5.0f, water_1 - 0.5f, _S50.height_3);
    float wDirt_0 = smoothstep(0.10000000149011612f, 0.20000000298023224f, slope_1) * (1.0f - wRock_0) * 0.60000002384185791f * smoothstep(0.64999997615814209f, 0.85000002384185791f, macro2_0) + (1.0f - _S54);
    float wWetSand_0 = 1.0f - smoothstep(water_1 + 0.20000000298023224f, water_1 + 1.6000000238418579f, _S50.height_3 + (macro_0 - 0.5f) * 1.2000000476837158f);
    thread array<float, int(6)> weights_0;
    weights_0[int(2)] = wSand_0 * (1.0f - wWetSand_0);
    weights_0[int(5)] = wSand_0 * wWetSand_0;
    float _S55 = wSnow_0 * (1.0f - wSand_0);
    weights_0[int(4)] = _S55;
    float _S56 = 1.0f - _S55;
    float _S57 = wRock_0 * _S56 * (1.0f - wSand_0 * 0.69999998807907104f);
    weights_0[int(1)] = _S57;
    float _S58 = 1.0f - _S57;
    float _S59 = wDirt_0 * _S58 * _S56;
    weights_0[int(3)] = _S59;
    weights_0[int(0)] = max(_S58 - wSand_0 - _S59 - _S55, 0.0f);
    thread array<Material_0, int(6)> mats_0;
    float3 _S60 = float3(0.0f) ;
    float3 rockBump_1 = _S60;
    uint i_0 = 0U;
    for(;;)
    {
        if(i_0 < 6U)
        {
        }
        else
        {
            break;
        }
        uint _S61 = i_0;
        float2 _S62 = float2(0.0f) ;
        mats_0[_S61] = makeMaterial_0(_S60, _S62, 1.0f, 0.0f);
        if((weights_0[i_0]) < 0.0099999997764825821f)
        {
            i_0 = i_0 + 1U;
            continue;
        }
        if(_S53)
        {
            array<float3, int(6)> flat_0 = { { float3(0.05000000074505806f, 0.079999998211860657f, 0.019999999552965164f), float3(0.15000000596046448f, 0.12999999523162842f, 0.10999999940395355f), float3(0.44999998807907104f, 0.37999999523162842f, 0.2199999988079071f), float3(0.090000003576278687f, 0.064999997615814209f, 0.039999999105930328f), float3(0.80000001192092896f, 0.85000002384185791f, 0.92000001668930054f), float3(0.20000000298023224f, 0.17000000178813934f, 0.11999999731779099f) } };
            mats_0[_S61] = makeMaterial_0(flat_0[i_0], _S62, 0.89999997615814209f, 0.5f);
            i_0 = i_0 + 1U;
            continue;
        }
        if(i_0 == 1U)
        {
            Triplanar_0 _S63 = triplanarMaterial_0((&kernelContext_7)->materialAlbedo_0, (&kernelContext_7)->materialSurface_0, _S50.worldPos_0, n_2, 1U, &kernelContext_7);
            mats_0[_S61] = _S63.m_2;
            rockBump_0 = _S63.bump3_0;
        }
        else
        {
            Material_0 _S64 = untiledMaterial_0((&kernelContext_7)->materialAlbedo_0, (&kernelContext_7)->materialSurface_0, _S51, i_0, _S52, &kernelContext_7);
            mats_0[_S61] = _S64;
            rockBump_0 = rockBump_1;
        }
        rockBump_1 = rockBump_0;
        i_0 = i_0 + 1U;
    }
    float best_0 = 0.0f;
    i_0 = 0U;
    for(;;)
    {
        if(i_0 < 6U)
        {
        }
        else
        {
            break;
        }
        float _S65 = max(best_0, weights_0[i_0] + (&mats_0[i_0])->height_0 * weights_0[i_0] * 0.60000002384185791f);
        uint _S66 = i_0 + 1U;
        best_0 = _S65;
        i_0 = _S66;
    }
    thread array<float, int(6)> blendW_0;
    i_0 = 0U;
    float total_0 = 0.0f;
    for(;;)
    {
        if(i_0 < 6U)
        {
        }
        else
        {
            break;
        }
        uint _S67 = i_0;
        uint _S68 = i_0;
        if((weights_0[_S68]) > 0.0099999997764825821f)
        {
            roughness_4 = max(weights_0[_S68] + (&mats_0[i_0])->height_0 * weights_0[_S68] * 0.60000002384185791f - best_0 + 0.25f, 0.0f);
        }
        else
        {
            roughness_4 = 0.0f;
        }
        blendW_0[_S67] = roughness_4;
        float total_1 = total_0 + roughness_4;
        i_0 = i_0 + 1U;
        total_0 = total_1;
    }
    float2 _S69 = float2(0.0f) ;
    i_0 = 0U;
    rockBump_0 = _S60;
    roughness_4 = 0.0f;
    float3 bump3_1 = _S60;
    float2 bump_3 = _S69;
    for(;;)
    {
        if(i_0 < 6U)
        {
        }
        else
        {
            break;
        }
        float w_3 = blendW_0[i_0] / max(total_0, 9.9999997473787516e-05f);
        uint _S70 = i_0;
        float3 _S71 = float3(w_3) ;
        float3 albedo_3 = rockBump_0 + (&mats_0[_S70])->albedo_0 * _S71;
        float roughness_5 = roughness_4 + (&mats_0[_S70])->roughness_0 * w_3;
        if(i_0 == 1U)
        {
            bump3_1 = bump3_1 + rockBump_1 * _S71;
        }
        else
        {
            bump_3 = bump_3 + (&mats_0[_S70])->bump_0 * float2(w_3) ;
        }
        i_0 = i_0 + 1U;
        rockBump_0 = albedo_3;
        roughness_4 = roughness_5;
    }
    float _S72 = max(total_0, 9.9999997473787516e-05f);
    float grassShare_0 = blendW_0[int(0)] / _S72;
    float3 albedo_4 = rockBump_0 * mix(float3(1.0f) , float3(0.62000000476837158f, 0.69999998807907104f, 0.6600000262260437f), float3((smoothstep(45.0f, 110.0f, _S50.height_3) * grassShare_0)) );
    float3 albedo_5 = mix(albedo_4, albedo_4 * float3(1.4500000476837158f, 1.1499999761581421f, 0.80000001192092896f), float3((smoothstep(0.62000000476837158f, 0.89999997615814209f, macro2_0 * 0.60000002384185791f + macro_0 * 0.5f) * 0.60000002384185791f * grassShare_0)) ) * float3((0.85000002384185791f + 0.30000001192092896f * macro_0)) ;
    float _S73 = forestDensity_0(_S50.height_3, slope_1, water_1, _S51, (&kernelContext_7)->noise_0, &kernelContext_7);
    float _S74 = max(wetness_0, (1.0f - smoothstep(water_1 + 0.10000000149011612f, water_1 + 0.69999998807907104f, _S50.height_3)) * (1.0f - blendW_0[int(5)] / _S72));
    float3 albedo_6 = mix(albedo_5, albedo_5 * float3(0.55000001192092896f, 0.47999998927116394f, 0.40000000596046448f), float3((_S73 * 0.80000001192092896f)) ) * float3(mix(0.55000001192092896f, 1.0f, _S54))  * float3(mix(1.0f, 0.55000001192092896f, _S74)) ;
    float roughness_6 = mix(roughness_4, roughness_4 * 0.34999999403953552f, _S74 * (1.0f - 0.69999998807907104f * blendW_0[int(0)] / _S72));
    float3 shadingNormal_0 = normalize(n_2 + (float3(bump_3.x, 0.0f, bump_3.y) + bump3_1) * float3(0.60000002384185791f)  * float3((1.0f - smoothstep(150.0f, 700.0f, dist_0))) );
    float2 _S75 = float2(0.5f) ;
    float sunlight_0 = (((&kernelContext_7)->cloudShadow_0).sample(((&kernelContext_7)->linearClamp_0), ((_S51 - L_0.xz * float2((_S50.worldPos_0.y / L_0.y)) ) / float2((2.0f * u_1->params_0.w))  + _S75), level((0.0f)))).x;
    float halfSize_1 = (u_1->params_0.x - 1.0f) * u_1->params_0.y * 0.5f;
    float ao_0 = (((&kernelContext_7)->terrainLighting_0).sample(((&kernelContext_7)->linearClamp_0), (((_S51 + float2(halfSize_1) ) / float2(u_1->params_0.y)  + _S75) / float2(float(textureSize_0((&kernelContext_7)->terrainLighting_0).x)) ), level((0.0f)))).z;
    float _S76 = terrainSunVisibility_0(_S50.worldPos_0, halfSize_1, u_1->params_0.y, (&kernelContext_7)->terrainLighting_0, &kernelContext_7);
    float sunlight_1 = sunlight_0 * (_S76 * u_1->weather_0.y);
    float _S77 = objectShadow_0(_S50.worldPos_0, n_2, dist_0, (&kernelContext_7)->shadowMap_0, &kernelContext_7);
    float sunlight_2 = sunlight_1 * _S77;
    float ao_1 = ao_0 * (1.0f - 0.5f * _S73);
    float NdotL_1 = saturate(dot(shadingNormal_0, L_0));
    float3 _S78 = sampleSky_0(float3(0.0f, 1.0f, 0.0f), L_0, (&kernelContext_7)->skyView_0, &kernelContext_7);
    float3 _S79 = sampleSky_0(normalize(float3(shadingNormal_0.x, 0.15000000596046448f, shadingNormal_0.z)), L_0, (&kernelContext_7)->skyView_0, &kernelContext_7);
    float3 _S80 = float3(3.1415927410125732f) ;
    float3 F0_1 = float3(0.039999999105930328f) ;
    float3 _S81 = float3(sunlight_2) ;
    float3 diffuse_0 = albedo_6 / _S80 * ((&kernelContext_7)->u_0->sunColor_0.xyz * float3(NdotL_1)  * _S81 + mix(_S79, _S78, float3((0.5f + 0.5f * shadingNormal_0.y)) ) * _S80 * float3(pow(ao_1, 1.5f))  * float3(u_1->weather_0.z)  + float3(((&kernelContext_7)->u_0->flash_0.w * 25.0f * exp(- distance(_S51, (&kernelContext_7)->u_0->flash_0.xz) / 600.0f))) );
    float3 specular_0 = specularGGX_0(shadingNormal_0, V_0, L_0, max(roughness_6, 0.05000000074505806f), F0_1) * (&kernelContext_7)->u_0->sunColor_0.xyz * _S81;
    float3 R_0 = reflect(- V_0, shadingNormal_0);
    float3 _S82 = float3((1.0f - roughness_6)) ;
    float3 envF_0 = F0_1 + (max(_S82, F0_1) - F0_1) * float3(pow(1.0f - saturate(dot(shadingNormal_0, V_0)), 5.0f)) ;
    float3 _S83 = sampleSky_0(normalize(float3(R_0.x, max(R_0.y, 0.019999999552965164f), R_0.z)), L_0, (&kernelContext_7)->skyView_0, &kernelContext_7);
    float3 lit_0 = diffuse_0 + specular_0 + _S83 * envF_0 * _S82 * float3(ao_1) ;
    float3 _S84 = sampleSky_0(normalize(float3(- V_0.x, max(- V_0.y, 0.029999999329447746f), - V_0.z)), L_0, (&kernelContext_7)->skyView_0, &kernelContext_7);
    pixelOutput_0 _S85 = { float4(mix(lit_0, _S84, float3((1.0f - exp(- dist_0 * u_1->weather_0.w))) ), 1.0f) };
    return _S85;
}
} // namespace terrain_fragment
