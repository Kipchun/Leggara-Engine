// Generated from Shaders/Water.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace shore_init {
uint2 textureSize_0(texture2d<float, access::write> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

bool isWater_0(texture2d<float, access::sample> heightMap_0, int2 c_0, int n_0, float waterLevel_0)
{
    int3 _S1 = int3(uint3(uint2(clamp(c_0, int2(int(0)) , int2((n_0 - int(1))) )), 0U));
    return (((heightMap_0).read(vec<uint,2>(((_S1)).xy), uint(((_S1)).z))).x) < waterLevel_0;
}

struct KernelContext_0
{
    texture2d<float, access::write> seedsOut_0;
    float constant* waterLevel_1;
    texture2d<float, access::sample> heightMap_1;
};

[[kernel]] void shore_init(uint3 gid_0 [[thread_position_in_grid]], texture2d<float, access::write> seedsOut_1 [[texture(1)]], float constant* waterLevel_2 [[buffer(0)]], texture2d<float, access::sample> heightMap_2 [[texture(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->seedsOut_0 = seedsOut_1;
    (&kernelContext_0)->waterLevel_1 = waterLevel_2;
    (&kernelContext_0)->heightMap_1 = heightMap_2;
    uint2 gid_1 = gid_0.xy;
    uint2 _S2 = textureSize_0(seedsOut_1);
    int n_1 = int(_S2.x);
    bool boundary_0;
    if(int(gid_1.x) >= n_1)
    {
        boundary_0 = true;
    }
    else
    {
        boundary_0 = int(gid_1.y) >= n_1;
    }
    if(boundary_0)
    {
        return;
    }
    int2 _S3 = int2(gid_1);
    float _S4 = *(&kernelContext_0)->waterLevel_1;
    bool w_1 = isWater_0((&kernelContext_0)->heightMap_1, _S3, n_1, *(&kernelContext_0)->waterLevel_1);
    int2 _S5 = int2(int(1), int(0));
    if(w_1 != (isWater_0((&kernelContext_0)->heightMap_1, _S3 + _S5, n_1, *(&kernelContext_0)->waterLevel_1)))
    {
        boundary_0 = true;
    }
    else
    {
        boundary_0 = w_1 != (isWater_0((&kernelContext_0)->heightMap_1, _S3 - _S5, n_1, _S4));
    }
    if(boundary_0)
    {
        boundary_0 = true;
    }
    else
    {
        boundary_0 = w_1 != (isWater_0((&kernelContext_0)->heightMap_1, _S3 + int2(int(0), int(1)), n_1, _S4));
    }
    if(boundary_0)
    {
        boundary_0 = true;
    }
    else
    {
        boundary_0 = w_1 != (isWater_0((&kernelContext_0)->heightMap_1, _S3 - int2(int(0), int(1)), n_1, _S4));
    }
    float4 _S6;
    if(boundary_0)
    {
        _S6 = float4(float2(gid_1), 0.0f, 0.0f);
    }
    else
    {
        _S6 = float4(int4(int(-1)) );
    }
    (&kernelContext_0)->seedsOut_0.write(_S6,gid_1);
    return;
}
} // namespace shore_init

namespace shore_jfa {
uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

struct KernelContext_0
{
    texture2d<float, access::sample> src_0;
    int constant* stepSize_0;
    texture2d<float, access::write> dst_0;
};

[[kernel]] void shore_jfa(uint3 gid_0 [[thread_position_in_grid]], texture2d<float, access::sample> src_1 [[texture(0)]], int constant* stepSize_1 [[buffer(0)]], texture2d<float, access::write> dst_1 [[texture(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->src_0 = src_1;
    (&kernelContext_0)->stepSize_0 = stepSize_1;
    (&kernelContext_0)->dst_0 = dst_1;
    uint2 gid_1 = gid_0.xy;
    int n_0 = int(textureSize_0(src_1).x);
    bool _S1;
    if(int(gid_1.x) >= n_0)
    {
        _S1 = true;
    }
    else
    {
        _S1 = int(gid_1.y) >= n_0;
    }
    if(_S1)
    {
        return;
    }
    float2 _S2 = float2(gid_1);
    float2 _S3 = float2(int2(int(-1)) );
    float bestDist_0 = (as_type<float>((2139095040U)));
    float2 best_0 = _S3;
    int dy_0 = int(-1);
    for(;;)
    {
        if(dy_0 <= int(1))
        {
        }
        else
        {
            break;
        }
        float bestDist_1 = bestDist_0;
        float2 best_1 = best_0;
        int dx_0 = int(-1);
        for(;;)
        {
            if(dx_0 <= int(1))
            {
            }
            else
            {
                break;
            }
            int2 c_0 = int2(gid_1) + int2(dx_0, dy_0) * int2(*(&kernelContext_0)->stepSize_0) ;
            if(any(c_0 < (int2(int(0)) )))
            {
                _S1 = true;
            }
            else
            {
                _S1 = any(c_0 >= (int2(n_0) ));
            }
            if(_S1)
            {
                dx_0 = dx_0 + int(1);
                continue;
            }
            int3 _S4 = int3(uint3(uint2(c_0), 0U));
            float2 seed_0 = (((&kernelContext_0)->src_0).read(vec<uint,2>(((_S4)).xy), uint(((_S4)).z))).xy;
            if((seed_0.x) < 0.0f)
            {
                dx_0 = dx_0 + int(1);
                continue;
            }
            float d_0 = distance(seed_0, _S2);
            float bestDist_2;
            float2 best_2;
            if(d_0 < bestDist_1)
            {
                bestDist_2 = d_0;
                best_2 = seed_0;
            }
            else
            {
                bestDist_2 = bestDist_1;
                best_2 = best_1;
            }
            bestDist_1 = bestDist_2;
            best_1 = best_2;
            dx_0 = dx_0 + int(1);
        }
        int _S5 = dy_0 + int(1);
        bestDist_0 = bestDist_1;
        best_0 = best_1;
        dy_0 = _S5;
    }
    (&kernelContext_0)->dst_0.write(float4(best_0, 0.0f, 0.0f),gid_1);
    return;
}
} // namespace shore_jfa

namespace shore_finish {
uint2 textureSize_0(texture2d<float, access::write> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

bool isWater_0(texture2d<float, access::sample> heightMap_0, int2 c_0, int n_0, float waterLevel_0)
{
    int3 _S1 = int3(uint3(uint2(clamp(c_0, int2(int(0)) , int2((n_0 - int(1))) )), 0U));
    return (((heightMap_0).read(vec<uint,2>(((_S1)).xy), uint(((_S1)).z))).x) < waterLevel_0;
}

struct KernelContext_0
{
    float2 constant* finishParams_0;
    texture2d<float, access::write> distanceOut_0;
    texture2d<float, access::sample> seeds_0;
    texture2d<float, access::sample> finishHeightMap_0;
};

[[kernel]] void shore_finish(uint3 gid_0 [[thread_position_in_grid]], float2 constant* finishParams_1 [[buffer(0)]], texture2d<float, access::write> distanceOut_1 [[texture(2)]], texture2d<float, access::sample> seeds_1 [[texture(0)]], texture2d<float, access::sample> finishHeightMap_1 [[texture(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->finishParams_0 = finishParams_1;
    (&kernelContext_0)->distanceOut_0 = distanceOut_1;
    (&kernelContext_0)->seeds_0 = seeds_1;
    (&kernelContext_0)->finishHeightMap_0 = finishHeightMap_1;
    uint2 gid_1 = gid_0.xy;
    float2 p_0 = *finishParams_1;
    uint2 _S2 = textureSize_0(distanceOut_1);
    int n_1 = int(_S2.x);
    bool _S3;
    if(int(gid_1.x) >= n_1)
    {
        _S3 = true;
    }
    else
    {
        _S3 = int(gid_1.y) >= n_1;
    }
    if(_S3)
    {
        return;
    }
    int3 _S4 = int3(uint3(gid_1, 0U));
    float2 seed_0 = (((&kernelContext_0)->seeds_0).read(vec<uint,2>(((_S4)).xy), uint(((_S4)).z))).xy;
    bool w_1 = isWater_0((&kernelContext_0)->finishHeightMap_0, int2(gid_1), n_1, p_0.x);
    float d_0;
    if((seed_0.x) < 0.0f)
    {
        d_0 = 1000.0f;
    }
    else
    {
        d_0 = distance(seed_0, float2(gid_1)) * p_0.y;
    }
    if(w_1)
    {
    }
    else
    {
        d_0 = - d_0;
    }
    (&kernelContext_0)->distanceOut_0.write(float4(d_0) ,gid_1);
    return;
}
} // namespace shore_finish

namespace shore_fetch {
uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

struct KernelContext_0
{
    texture2d<float, access::sample> dist_0;
    float constant* metersPerTexel_0;
    texture2d<float, access::write> fetchOut_0;
};

[[kernel]] void shore_fetch(uint3 gid_0 [[thread_position_in_grid]], texture2d<float, access::sample> dist_1 [[texture(0)]], float constant* metersPerTexel_1 [[buffer(0)]], texture2d<float, access::write> fetchOut_1 [[texture(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->dist_0 = dist_1;
    (&kernelContext_0)->metersPerTexel_0 = metersPerTexel_1;
    (&kernelContext_0)->fetchOut_0 = fetchOut_1;
    uint2 gid_1 = gid_0.xy;
    int n_0 = int(textureSize_0(dist_1).x);
    bool _S1;
    if(int(gid_1.x) >= n_0)
    {
        _S1 = true;
    }
    else
    {
        _S1 = int(gid_1.y) >= n_0;
    }
    if(_S1)
    {
        return;
    }
    int3 _S2 = int3(uint3(gid_1, 0U));
    float s_0 = (((&kernelContext_0)->dist_0).read(vec<uint,2>(((_S2)).xy), uint(((_S2)).z))).x;
    float fetch_0 = s_0;
    int ring_0 = int(1);
    for(;;)
    {
        if(ring_0 <= int(2))
        {
        }
        else
        {
            break;
        }
        float _S3 = 20.0f * float(ring_0) / *(&kernelContext_0)->metersPerTexel_0;
        int i_0 = int(0);
        for(;;)
        {
            if(i_0 < int(16))
            {
            }
            else
            {
                break;
            }
            float a_0 = float(i_0) * 0.39269909262657166f;
            int3 _S4 = int3(uint3(uint2(clamp(int2(gid_1) + int2(round(float2(cos(a_0), sin(a_0)) * float2(_S3) )), int2(int(0)) , int2((n_0 - int(1))) )), 0U));
            float _S5 = max(fetch_0, (((&kernelContext_0)->dist_0).read(vec<uint,2>(((_S4)).xy), uint(((_S4)).z))).x);
            int _S6 = i_0 + int(1);
            fetch_0 = _S5;
            i_0 = _S6;
        }
        ring_0 = ring_0 + int(1);
    }
    (&kernelContext_0)->fetchOut_0.write(float4(s_0, fetch_0, 0.0f, 0.0f),gid_1);
    return;
}
} // namespace shore_fetch

namespace water_fullscreen_vertex {
struct water_fullscreen_vertex_Result_0
{
    float4 position_0 [[position]];
    float2 uv_0 [[user(_SLANG_ATTR)]];
};

struct FullscreenOut_0
{
    float4 position_1;
    float2 uv_1;
};

[[vertex]] water_fullscreen_vertex_Result_0 water_fullscreen_vertex(uint vid_0 [[vertex_id]])
{
    float _S1 = float((vid_0 << 1U) & 2U);
    float _S2 = float(vid_0 & 2U);
    thread FullscreenOut_0 o_0;
    (&o_0)->position_1 = float4(float2(_S1, _S2) * float2(2.0f)  - float2(1.0f) , 0.0f, 1.0f);
    (&o_0)->uv_1 = float2(_S1, 1.0f - _S2);
    thread water_fullscreen_vertex_Result_0 _S3;
    (&_S3)->position_0 = o_0.position_1;
    (&_S3)->uv_0 = o_0.uv_1;
    return _S3;
}
} // namespace water_fullscreen_vertex

namespace water_fragment {
constant array<float3, int(8)> windWaves_0 = { { float3(0.0f, 4.3000001907348633f, 0.029999999329447746f), float3(0.43999999761581421f, 2.9000000953674316f, 0.019999999552965164f), float3(-0.51999998092651367f, 2.0999999046325684f, 0.014999999664723873f), float3(0.87000000476837158f, 1.5499999523162842f, 0.0099999997764825821f), float3(-0.25999999046325684f, 1.1299999952316284f, 0.0080000003799796104f), float3(1.2200000286102295f, 0.82999998331069946f, 0.004999999888241291f), float3(-0.95999997854232788f, 0.61000001430511475f, 0.0040000001899898052f), float3(0.17000000178813934f, 0.44999998807907104f, 0.0030000000260770321f) } };
struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct WaterUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 viewProjection_0;
    _MatrixStorage_float4x4_ColMajornatural_0 invViewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 weather_0;
    float4 params_0;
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
    WaterUniforms_natural_0 constant* uniforms_0;
    texture2d<float, access::sample> sceneColor_0;
    sampler skySampler_0;
    texture2d<float, access::sample> skyView_0;
    texture2d<float, access::sample> sceneDepth_0;
    texture2d<float, access::sample> waterHeightMap_0;
    sampler linearClamp_0;
    texture2d<float, access::sample> cloudShadow_0;
    texture2d<float, access::sample> terrainLighting_0;
    sampler linearRepeat_0;
    texture2d<float, access::sample> shoreDistance_0;
    texture3d<float, access::sample> noise_0;
    ShadowUniforms_natural_0 constant* shadows_0;
    sampler shadowCompareSampler_0;
    texture2d_array<float, access::sample> shadowMap_0;
};

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_0)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_0->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float groundHeight_0(float2 xz_0, float halfSize_0, float cell_0, texture2d<float, access::sample> heightMap_0)
{
    float2 g_0 = clamp((xz_0 + float2(halfSize_0) ) / float2(cell_0) , float2(0.0f) , float2((float(textureSize_0(heightMap_0).x - 1U) - 0.0010000000474974513f)) );
    float2 _S1 = floor(g_0);
    uint2 _S2 = uint2(_S1);
    float2 f_0 = g_0 - _S1;
    int3 _S3 = int3(uint3(_S2, 0U));
    int3 _S4 = int3(uint3(_S2 + uint2(1U, 0U), 0U));
    int3 _S5 = int3(uint3(_S2 + uint2(0U, 1U), 0U));
    int3 _S6 = int3(uint3(_S2 + uint2(1U, 1U), 0U));
    float _S7 = f_0.x;
    return mix(mix(((heightMap_0).read(vec<uint,2>(((_S3)).xy), uint(((_S3)).z))).x, ((heightMap_0).read(vec<uint,2>(((_S4)).xy), uint(((_S4)).z))).x, _S7), mix(((heightMap_0).read(vec<uint,2>(((_S5)).xy), uint(((_S5)).z))).x, ((heightMap_0).read(vec<uint,2>(((_S6)).xy), uint(((_S6)).z))).x, _S7), f_0.y);
}

float terrainSunVisibility_0(float3 p_0, float halfSize_1, float cell_1, texture2d<float, access::sample> lighting_0, KernelContext_0 thread* kernelContext_1)
{
    float2 uv_0 = ((p_0.xz + float2(halfSize_1) ) / float2(cell_1)  + float2(0.5f) ) / float2(float(textureSize_0(lighting_0).x)) ;
    bool _S8;
    if(any(uv_0 < (float2(0.0f) )))
    {
        _S8 = true;
    }
    else
    {
        _S8 = any(uv_0 > (float2(1.0f) ));
    }
    if(_S8)
    {
        return 1.0f;
    }
    float2 sh_0 = ((lighting_0).sample((kernelContext_1->linearClamp_0), (uv_0), level((0.0f)))).xy;
    return saturate((p_0.y - sh_0.x) / (1.0f + sh_0.y * 0.029999999329447746f) + 0.5f);
}

struct WaveSample_0
{
    float height_0;
    float crest_0;
    float sets_0;
    float phase_0;
    float shore_0;
    float lakeSize_0;
};

WaveSample_0 sampleWaves_0(float2 xz_1, float time_0, float energy_0, float halfSize_2, texture2d<float, access::sample> shoreDistance_1, texture3d<float, access::sample> noise_1, KernelContext_0 thread* kernelContext_2)
{
    float2 shoreSample_0 = ((shoreDistance_1).sample((kernelContext_2->linearClamp_0), (xz_1 / float2((2.0f * halfSize_2))  + float2(0.5f) ), level((0.0f)))).xy;
    thread WaveSample_0 w_1;
    float _S9 = shoreSample_0.x;
    (&w_1)->shore_0 = _S9;
    float _S10 = smoothstep(3.0f, 18.0f, shoreSample_0.y);
    (&w_1)->lakeSize_0 = _S10;
    float _S11 = (_S9 + ((noise_1).sample((kernelContext_2->linearRepeat_0), (float3(xz_1 * float2(0.02222222276031971f) , 0.37000000476837158f)), level((0.0f)))).x * 14.0f) * 0.6981317400932312f + time_0 * 2.4000000953674316f * 0.6981317400932312f;
    (&w_1)->phase_0 = _S11;
    float c_0 = 0.5f + 0.5f * cos(_S11 + 0.69999998807907104f * (1.0f - smoothstep(1.0f, 14.0f, _S9)) * sin(_S11));
    (&w_1)->crest_0 = c_0;
    float sets_1 = saturate(0.5f + 0.5f * sin(time_0 * 0.31000000238418579f + ((noise_1).sample((kernelContext_2->linearRepeat_0), (float3(xz_1 * float2(0.0083333337679505348f) , 0.70999997854232788f)), level((0.0f)))).x * 25.0f));
    (&w_1)->sets_0 = sets_1;
    float amplitude_0 = 0.070000000298023224f * energy_0 * (0.34999999403953552f + 0.64999997615814209f * sets_1) * (1.0f - smoothstep(12.0f, 32.0f, _S9)) * (1.0f + 1.5f * (1.0f - smoothstep(0.0f, 12.0f, _S9))) * _S10;
    if(_S9 >= 0.0f)
    {
        (&w_1)->height_0 = amplitude_0 * (2.0f * c_0 * c_0 - 0.5f * smoothstep(0.0f, 3.0f, (&w_1)->shore_0));
    }
    else
    {
        (&w_1)->height_0 = amplitude_0 * 2.0f * c_0 * c_0 * exp((&w_1)->shore_0 / 3.0f);
    }
    return w_1;
}

float gustAt_0(float2 xz_2, float time_1, texture3d<float, access::sample> noise_2, KernelContext_0 thread* kernelContext_3)
{
    float2 drift_0 = float2(0.92000001668930054f, 0.38999998569488525f) * float2(time_1)  * float2(3.0f) ;
    return 0.34999999403953552f + saturate((((noise_2).sample((kernelContext_3->linearRepeat_0), (float3((xz_2 - drift_0) / float2(160.0f) , 0.12999999523162842f)), level((0.0f)))).x - 0.55000001192092896f) / 0.34999999403953552f) * saturate((((noise_2).sample((kernelContext_3->linearRepeat_0), (float3((xz_2 - drift_0 * float2(0.5f) ) / float2(610.0f) , 0.61000001430511475f)), level((0.0f)))).x - 0.44999998807907104f) / 0.40000000596046448f + 0.30000001192092896f);
}

float2 windSlope_0(float2 xz_3, float time_2, float strength_0, float footprint_0, float gust_0, texture3d<float, access::sample> noise_3, float thread* variance_0, KernelContext_0 thread* kernelContext_4)
{
    float2 _S12 = float2(37.0f) ;
    float2 _S13 = xz_3 + (float2(((noise_3).sample((kernelContext_4->linearRepeat_0), (float3(xz_3 / _S12, 0.28999999165534973f)), level((0.0f)))).y, ((noise_3).sample((kernelContext_4->linearRepeat_0), (float3(xz_3 / _S12, 0.82999998331069946f)), level((0.0f)))).y) * float2(8.0f)  - float2(4.0f) );
    float2 _S14 = float2(0.0f) ;
    *variance_0 = 0.0f;
    int i_0 = int(0);
    float2 g_1 = _S14;
    for(;;)
    {
        if(i_0 < int(8))
        {
        }
        else
        {
            break;
        }
        float a_0 = windWaves_0[i_0].x;
        float _S15 = cos(a_0);
        float _S16 = sin(a_0);
        float2 d_0 = float2(0.92000001668930054f * _S15 - 0.38999998569488525f * _S16, 0.92000001668930054f * _S16 + 0.38999998569488525f * _S15);
        float wavelength_0 = windWaves_0[i_0].y;
        float k_0 = 6.2831854820251465f / wavelength_0;
        float slope_0 = windWaves_0[i_0].z * k_0 * strength_0 * gust_0;
        float visible_0 = 1.0f - smoothstep(0.15000000596046448f * wavelength_0, 0.5f * wavelength_0, footprint_0);
        float2 g_2 = g_1 + d_0 * float2((slope_0 * visible_0 * cos(dot(d_0, _S13) * k_0 + sqrt(9.8100004196166992f * k_0) * time_2 + float(i_0) * 1.7000000476837158f))) ;
        *variance_0 = *variance_0 + 0.5f * slope_0 * slope_0 * (1.0f - visible_0);
        i_0 = i_0 + int(1);
        g_1 = g_2;
    }
    return g_1;
}

float3 hash32_0(float2 cell_2)
{
    uint3 _S17 = uint3((as_type<uint2>((int2(cell_2)))), 2654435769U) * uint3(1664525U)  + uint3(1013904223U) ;
    thread uint3 v_0 = _S17;
    v_0.x = v_0.x + _S17.y * _S17.z;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    uint3 _S18 = v_0 ^ (v_0 >> (uint3(16U) ));
    v_0 = _S18;
    v_0.x = v_0.x + _S18.y * _S18.z;
    v_0.y = v_0.y + v_0.z * v_0.x;
    v_0.z = v_0.z + v_0.x * v_0.y;
    return float3(v_0) * float3(2.32830643653869629e-10f) ;
}

float2 rippleSlope_0(float2 xz_4, float time_3, float rain_0)
{
    if(rain_0 <= 0.0f)
    {
        return float2(0.0f) ;
    }
    float2 _S19 = float2(0.0f) ;
    int layer_0 = int(0);
    float2 g_3 = _S19;
    for(;;)
    {
        if(layer_0 < int(2))
        {
        }
        else
        {
            break;
        }
        float _S20 = float(layer_0);
        float2 pos_0 = xz_4 * float2(1.6000000238418579f)  + float2((_S20 * 0.37000000476837158f)) ;
        float3 h_1 = hash32_0(floor(pos_0) + float2((_S20 * 17.0f)) );
        if((h_1.z) > rain_0)
        {
            layer_0 = layer_0 + int(1);
            continue;
        }
        float2 _S21 = float2(0.5f) ;
        float2 toDrop_0 = fract(pos_0) - _S21 - (h_1.xy - _S21) * _S21;
        float r_0 = length(toDrop_0);
        float age_0 = fract(time_3 * 1.2000000476837158f + h_1.x * 7.0f);
        float d_1 = r_0 - age_0 * 0.44999998807907104f;
        g_3 = g_3 + toDrop_0 / float2(max(r_0, 0.0010000000474974513f))  * float2((sin(d_1 * 45.0f) * exp(- d_1 * d_1 * 400.0f) * (1.0f - age_0))) ;
        layer_0 = layer_0 + int(1);
    }
    return g_3 * float2(0.25f) ;
}

float3 surfaceNormal_0(float2 xz_5, const WaveSample_0 thread* ws_0, float time_4, float energy_1, float halfSize_3, float detailFade_0, float footprint_1, float chopStrength_0, float rain_1, texture2d<float, access::sample> shoreDistance_2, texture3d<float, access::sample> noise_4, float thread* variance_1, KernelContext_0 thread* kernelContext_5)
{
    WaveSample_0 _S22 = sampleWaves_0(xz_5 + float2(0.30000001192092896f, 0.0f), time_4, energy_1, halfSize_3, shoreDistance_2, noise_4, kernelContext_5);
    WaveSample_0 _S23 = sampleWaves_0(xz_5 + float2(0.0f, 0.30000001192092896f), time_4, energy_1, halfSize_3, shoreDistance_2, noise_4, kernelContext_5);
    float2 grad_0 = float2(_S22.height_0 - ws_0->height_0, _S23.height_0 - ws_0->height_0) / float2(0.30000001192092896f)  * float2(detailFade_0) ;
    float _S24 = gustAt_0(xz_5, time_4, noise_4, kernelContext_5);
    float2 _S25 = windSlope_0(xz_5, time_4, chopStrength_0, footprint_1, _S24, noise_4, variance_1, kernelContext_5);
    float2 grad_1 = grad_0 + _S25 + float2((1.0f - smoothstep(0.029999999329447746f, 0.11999999731779099f, footprint_1)))  * rippleSlope_0(xz_5, time_4, rain_1);
    return normalize(float3(- grad_1.x, 1.0f, - grad_1.y));
}

float causticsAt_0(float3 bed_0, float waterLevel_0, float time_5, float sun_0, texture3d<float, access::sample> noise_5, KernelContext_0 thread* kernelContext_6)
{
    float bedDepth_0 = waterLevel_0 - bed_0.y;
    if(bedDepth_0 <= 0.0f)
    {
        return 0.0f;
    }
    float _S26 = bed_0.x;
    float _S27 = bed_0.z;
    float2 _S28 = bed_0.xz;
    return pow(saturate((((noise_5).sample((kernelContext_6->linearRepeat_0), (float3(_S28 * float2(0.11999999731779099f)  + float2((time_5 * 0.014999999664723873f)) , time_5 * 0.02500000037252903f)), level((0.0f)))).y * 0.55000001192092896f + ((noise_5).sample((kernelContext_6->linearRepeat_0), (float3(float2(_S26 * 0.80000001192092896f - _S27 * 0.60000002384185791f, _S26 * 0.60000002384185791f + _S27 * 0.80000001192092896f) * float2(0.071000002324581146f)  - float2((time_5 * 0.010999999940395355f)) , 0.5f + time_5 * 0.018999999389052391f)), level((0.0f)))).y * 0.44999998807907104f - 0.5f) * 3.2000000476837158f), 2.0f) * exp(- bedDepth_0 * 0.25f) * sun_0 * saturate((((noise_5).sample((kernelContext_6->linearRepeat_0), (float3(_S28 / float2(70.0f) , 0.43999999761581421f)), level((0.0f)))).x - 0.5f) * 3.0f + 0.60000002384185791f);
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float2 uv_1 [[user(_SLANG_ATTR)]];
};

float viewDistance_0(float2 _S29, float _S30, float2 _S31, KernelContext_0 thread* kernelContext_7)
{
    if(_S30 >= 1.0f)
    {
        return (as_type<float>((2139095040U)));
    }
    float2 uv_2 = _S29 / _S31;
    float4 w_2 = (((float4(uv_2.x * 2.0f - 1.0f, 1.0f - uv_2.y * 2.0f, _S30, 1.0f)) * (matrix<float,int(4),int(4)> (kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(0)][int(0)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(1)][int(0)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(2)][int(0)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(3)][int(0)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(0)][int(1)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(1)][int(1)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(2)][int(1)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(3)][int(1)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(0)][int(2)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(1)][int(2)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(2)][int(2)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(3)][int(2)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(0)][int(3)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(1)][int(3)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(2)][int(3)], kernelContext_7->uniforms_0->invViewProjection_0.data_0[int(3)][int(3)]))));
    return distance(w_2.xyz / float3(w_2.w) , kernelContext_7->uniforms_0->cameraPosition_0.xyz);
}

float sunlightAt_0(float3 _S32, float3 _S33, texture2d<float, access::sample> _S34, KernelContext_0 thread* kernelContext_8)
{
    return ((_S34).sample((kernelContext_8->linearClamp_0), ((_S32.xz - _S33.xz * float2((_S32.y / _S33.y)) ) / float2((2.0f * kernelContext_8->uniforms_0->params_0.x))  + float2(0.5f) ), level((0.0f)))).x * kernelContext_8->uniforms_0->weather_0.y;
}

float objectShadow_0(float3 _S35, float3 _S36, float _S37, texture2d_array<float, access::sample> _S38, KernelContext_0 thread* kernelContext_9)
{
    float4 _S39 = kernelContext_9->shadows_0->splits_0;
    uint c_1;
    if(_S37 < (kernelContext_9->shadows_0->splits_0.x))
    {
        c_1 = 0U;
    }
    else
    {
        if(_S37 < (_S39.y))
        {
            c_1 = 1U;
        }
        else
        {
            c_1 = 2U;
        }
    }
    float _S40 = _S39.z;
    if(_S37 > _S40)
    {
        return 1.0f;
    }
    float4 lp_0 = (((float4(_S35 + _S36 * float3(kernelContext_9->shadows_0->texel_0[c_1])  * float3(1.5f) , 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(0)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(0)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(0)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(0)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(1)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(1)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(1)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(1)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(2)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(2)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(2)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(2)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(0)][int(3)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(1)][int(3)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(2)][int(3)], (&kernelContext_9->shadows_0->cascades_0)->data_1[c_1].data_0[int(3)][int(3)]))));
    float2 uv_3 = float2(lp_0.x * 0.5f + 0.5f, 0.5f - lp_0.y * 0.5f);
    float z_0 = lp_0.z - 0.00039999998989515007f;
    thread uint mapW_0;
    thread uint mapH_0;
    thread uint mapLayers_0;
    (*((&mapW_0)) = (_S38).get_width(0)),(*((&mapH_0)) = (_S38).get_height(0)),(*((&mapLayers_0)) = (_S38).get_array_size());
    float2 ts_0 = float2(0.5f)  / float2(float(mapW_0), float(mapH_0));
    float _S41 = ts_0.x;
    float _S42 = - _S41;
    float _S43 = ts_0.y;
    float _S44 = - _S43;
    float _S45 = float(c_1);
    float3 _S46 = float3(uv_3 + float2(_S42, _S44), _S45);
    depth2d_array<float, access::sample> _S47;
    {
        auto _slang_ordinary_texture = _S38;
        _S47 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S48 = ((_S47).sample_compare((kernelContext_9->shadowCompareSampler_0), ((_S46)).xy, uint(((_S46)).z), (z_0), level((0.0f))));
    float3 _S49 = float3(uv_3 + float2(_S41, _S44), _S45);
    depth2d_array<float, access::sample> _S50;
    {
        auto _slang_ordinary_texture = _S38;
        _S50 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S51 = ((_S50).sample_compare((kernelContext_9->shadowCompareSampler_0), ((_S49)).xy, uint(((_S49)).z), (z_0), level((0.0f))));
    float _S52 = _S48 + _S51;
    float3 _S53 = float3(uv_3 + float2(_S42, _S43), _S45);
    depth2d_array<float, access::sample> _S54;
    {
        auto _slang_ordinary_texture = _S38;
        _S54 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S55 = ((_S54).sample_compare((kernelContext_9->shadowCompareSampler_0), ((_S53)).xy, uint(((_S53)).z), (z_0), level((0.0f))));
    float _S56 = _S52 + _S55;
    float3 _S57 = float3(uv_3 + float2(_S41, _S43), _S45);
    depth2d_array<float, access::sample> _S58;
    {
        auto _slang_ordinary_texture = _S38;
        _S58 = *(depth2d_array<float, access::sample> thread*)(&_slang_ordinary_texture);
    }
    float _S59 = ((_S58).sample_compare((kernelContext_9->shadowCompareSampler_0), ((_S57)).xy, uint(((_S57)).z), (z_0), level((0.0f))));
    return mix(0.25f * (_S56 + _S59), 1.0f, smoothstep(_S40 * 0.80000001192092896f, _S40, _S37));
}

float traceReflection_0(float3 _S60, float3 _S61, float2 _S62, texture2d<float, access::sample> _S63, texture2d<float, access::sample> _S64, float3 thread* _S65, KernelContext_0 thread* kernelContext_10)
{
    float3 _S66 = kernelContext_10->uniforms_0->cameraPosition_0.xyz;
    float tPrev_0 = 0.0f;
    int i_1 = int(0);
    float stepLength_0 = 2.0f;
    for(;;)
    {
        if(i_1 < int(28))
        {
        }
        else
        {
            break;
        }
        float tCur_0 = tPrev_0 + stepLength_0;
        float stepLength_1 = stepLength_0 * 1.1799999475479126f;
        float3 q_0 = _S60 + _S61 * float3(tCur_0) ;
        matrix<float,int(4),int(4)>  _S67 = matrix<float,int(4),int(4)> (kernelContext_10->uniforms_0->viewProjection_0.data_0[int(0)][int(0)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(1)][int(0)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(2)][int(0)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(3)][int(0)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(0)][int(1)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(1)][int(1)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(2)][int(1)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(3)][int(1)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(0)][int(2)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(1)][int(2)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(2)][int(2)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(3)][int(2)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(0)][int(3)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(1)][int(3)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(2)][int(3)], kernelContext_10->uniforms_0->viewProjection_0.data_0[int(3)][int(3)]);
        float4 clip_0 = (((float4(q_0, 1.0f)) * (_S67)));
        float _S68 = clip_0.w;
        if(_S68 <= 0.0f)
        {
            return 0.0f;
        }
        float3 ndc_0 = clip_0.xyz / float3(_S68) ;
        float2 _S69 = float2(1.0f) ;
        if(any((abs(ndc_0.xy)) > _S69))
        {
            return 0.0f;
        }
        float2 pix_0 = float2(ndc_0.x * 0.5f + 0.5f, 0.5f - ndc_0.y * 0.5f) * _S62;
        float2 _S70 = _S62 - _S69;
        int3 _S71 = int3(uint3(uint2(min(pix_0, _S70)), 0U));
        float _S72 = ((_S63).read(vec<uint,2>(((_S71)).xy), uint(((_S71)).z)).x);
        if(_S72 < (ndc_0.z))
        {
            float _S73 = distance(q_0, _S66);
            float _S74 = viewDistance_0(pix_0, _S72, _S62, kernelContext_10);
            if((_S73 - _S74) > (stepLength_1 * 2.0f + 5.0f))
            {
                int _S75 = i_1 + int(1);
                tPrev_0 = tCur_0;
                i_1 = _S75;
                stepLength_0 = stepLength_1;
                continue;
            }
            float a_1 = tPrev_0;
            float b_0 = tCur_0;
            float2 pix_1 = pix_0;
            float3 ndc_1 = ndc_0;
            int j_0 = int(0);
            for(;;)
            {
                if(j_0 < int(5))
                {
                }
                else
                {
                    break;
                }
                float m_0 = 0.5f * (a_1 + b_0);
                float4 mc_0 = (((float4(_S60 + _S61 * float3(m_0) , 1.0f)) * (_S67)));
                float3 mn_0 = mc_0.xyz / float3(mc_0.w) ;
                float2 mp_0 = float2(mn_0.x * 0.5f + 0.5f, 0.5f - mn_0.y * 0.5f) * _S62;
                int3 _S76 = int3(uint3(uint2(clamp(mp_0, float2(int2(int(0)) ), _S70)), 0U));
                if(((_S63).read(vec<uint,2>(((_S76)).xy), uint(((_S76)).z)).x) < (mn_0.z))
                {
                    b_0 = m_0;
                    pix_1 = mp_0;
                    ndc_1 = mn_0;
                }
                else
                {
                    a_1 = m_0;
                }
                j_0 = j_0 + int(1);
            }
            int3 _S77 = int3(uint3(uint2(clamp(pix_1, float2(int2(int(0)) ), _S70)), 0U));
            *_S65 = ((_S64).read(vec<uint,2>(((_S77)).xy), uint(((_S77)).z))).xyz;
            float2 edge_0 = _S69 - smoothstep(float2(0.5f) , float2(1.0f) , abs(ndc_1.xy));
            return edge_0.x * edge_0.y;
        }
        int _S75 = i_1 + int(1);
        tPrev_0 = tCur_0;
        i_1 = _S75;
        stepLength_0 = stepLength_1;
    }
    return 0.0f;
}

[[fragment]] pixelOutput_0 water_fragment(pixelInput_0 _S78 [[stage_in]], float4 position_0 [[position]], WaterUniforms_natural_0 constant* uniforms_1 [[buffer(0)]], texture2d<float, access::sample> sceneColor_1 [[texture(0)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> skyView_2 [[texture(6)]], texture2d<float, access::sample> sceneDepth_1 [[texture(1)]], texture2d<float, access::sample> waterHeightMap_1 [[texture(5)]], sampler linearClamp_1 [[sampler(0)]], texture2d<float, access::sample> cloudShadow_1 [[texture(4)]], texture2d<float, access::sample> terrainLighting_1 [[texture(7)]], sampler linearRepeat_1 [[sampler(1)]], texture2d<float, access::sample> shoreDistance_3 [[texture(2)]], texture3d<float, access::sample> noise_6 [[texture(3)]], ShadowUniforms_natural_0 constant* shadows_1 [[buffer(1)]], sampler shadowCompareSampler_1 [[sampler(3)]], texture2d_array<float, access::sample> shadowMap_1 [[texture(8)]])
{
    thread KernelContext_0 kernelContext_11;
    (&kernelContext_11)->uniforms_0 = uniforms_1;
    (&kernelContext_11)->sceneColor_0 = sceneColor_1;
    (&kernelContext_11)->skySampler_0 = skySampler_1;
    (&kernelContext_11)->skyView_0 = skyView_2;
    (&kernelContext_11)->sceneDepth_0 = sceneDepth_1;
    (&kernelContext_11)->waterHeightMap_0 = waterHeightMap_1;
    (&kernelContext_11)->linearClamp_0 = linearClamp_1;
    (&kernelContext_11)->cloudShadow_0 = cloudShadow_1;
    (&kernelContext_11)->terrainLighting_0 = terrainLighting_1;
    (&kernelContext_11)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_11)->shoreDistance_0 = shoreDistance_3;
    (&kernelContext_11)->noise_0 = noise_6;
    (&kernelContext_11)->shadows_0 = shadows_1;
    (&kernelContext_11)->shadowCompareSampler_0 = shadowCompareSampler_1;
    (&kernelContext_11)->shadowMap_0 = shadowMap_1;
    float3 absorption_0 = float3(0.44999998807907104f, 0.075000002980232239f, 0.05000000074505806f);
    float3 waterGlow_0 = float3(0.0040000001899898052f, 0.035000000149011612f, 0.059999998658895493f);
    float2 _S79 = position_0.xy;
    int3 _S80 = int3(uint3(uint2(_S79), 0U));
    float4 _S81 = ((sceneColor_1).read(vec<uint,2>(((_S80)).xy), uint(((_S80)).z)));
    float3 cam_0 = uniforms_1->cameraPosition_0.xyz;
    float time_6 = uniforms_1->cameraPosition_0.w;
    float waterLevel_1 = uniforms_1->sunDirection_0.w;
    float halfSize_4 = uniforms_1->params_0.y;
    float energy_2 = uniforms_1->params_0.z;
    float cell_3 = uniforms_1->params_0.w;
    float3 L_0 = normalize(uniforms_1->sunDirection_0.xyz);
    float4 _S82 = uniforms_1->weather_0;
    float ambient_0 = uniforms_1->weather_0.z;
    float flash_0 = uniforms_1->weather_0.w;
    float3 _S83 = float3(0.0f, 1.0f, 0.0f);
    float3 _S84 = sampleSky_0(_S83, L_0, skyView_2, &kernelContext_11);
    uint2 _S85 = textureSize_0((&kernelContext_11)->sceneColor_0);
    float _S86 = float(_S85.y);
    float2 size_0 = float2(float(_S85.x), _S86);
    float2 uv_4 = _S79 / size_0;
    float4 farPoint_0 = (((float4(uv_4.x * 2.0f - 1.0f, 1.0f - uv_4.y * 2.0f, 1.0f, 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(0)][int(0)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(1)][int(0)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(2)][int(0)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(3)][int(0)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(0)][int(1)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(1)][int(1)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(2)][int(1)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(3)][int(1)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(0)][int(2)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(1)][int(2)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(2)][int(2)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(3)][int(2)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(0)][int(3)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(1)][int(3)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(2)][int(3)], (&kernelContext_11)->uniforms_0->invViewProjection_0.data_0[int(3)][int(3)]))));
    float3 dir_1 = normalize(farPoint_0.xyz / float3(farPoint_0.w)  - cam_0);
    float _S87 = viewDistance_0(_S79, (((&kernelContext_11)->sceneDepth_0).read(vec<uint,2>(((_S80)).xy), uint(((_S80)).z)).x), size_0, &kernelContext_11);
    float footprintScale_0 = 1.1499999761581421f / _S86;
    float _S88 = cam_0.y;
    float t_1;
    float path_0;
    WaveSample_0 ws_1;
    int i_2;
    bool seesBed_0;
    float3 seen_0;
    if(_S88 < waterLevel_1)
    {
        float2 _S89 = cam_0.xz;
        if(any((abs(_S89)) > (float2(halfSize_4) )))
        {
            seesBed_0 = true;
        }
        else
        {
            seesBed_0 = (groundHeight_0(_S89, halfSize_4, cell_3, (&kernelContext_11)->waterHeightMap_0)) >= _S88;
        }
        if(seesBed_0)
        {
            pixelOutput_0 _S90 = { _S81 };
            return _S90;
        }
        float _S91 = sunlightAt_0(cam_0, L_0, (&kernelContext_11)->cloudShadow_0, &kernelContext_11);
        float _S92 = terrainSunVisibility_0(cam_0, halfSize_4, cell_3, (&kernelContext_11)->terrainLighting_0, &kernelContext_11);
        float sun_1 = _S91 * _S92;
        float3 _S93 = (&kernelContext_11)->uniforms_0->sunColor_0.xyz;
        float3 _S94 = float3(sun_1) ;
        float3 light_0 = waterGlow_0 * (_S93 * _S94 * float3(0.44999998807907104f)  + _S84 * float3((2.5132741928100586f * ambient_0))  + float3((flash_0 * 12.0f)) );
        float3 _S95 = _S81.xyz;
        float _S96 = dir_1.y;
        if(_S96 > 9.9999997473787516e-05f)
        {
            t_1 = (waterLevel_1 - _S88) / _S96;
            i_2 = int(0);
            for(;;)
            {
                if(i_2 < int(3))
                {
                }
                else
                {
                    break;
                }
                WaveSample_0 _S97 = sampleWaves_0((cam_0 + dir_1 * float3(t_1) ).xz, time_6, energy_2, halfSize_4, (&kernelContext_11)->shoreDistance_0, (&kernelContext_11)->noise_0, &kernelContext_11);
                float _S98 = max((waterLevel_1 + _S97.height_0 - _S88) / _S96, 0.0f);
                int _S99 = i_2 + int(1);
                t_1 = _S98;
                ws_1 = _S97;
                i_2 = _S99;
            }
            if(t_1 < _S87)
            {
                float footprint_2 = t_1 * footprintScale_0 / max(_S96, 0.05000000074505806f);
                float2 _S100 = (cam_0 + dir_1 * float3(t_1) ).xz;
                float _S101 = energy_2 * (0.40000000596046448f + 0.60000002384185791f * ws_1.lakeSize_0);
                float _S102 = _S82.x;
                thread WaveSample_0 _S103 = ws_1;
                thread float roughness_0;
                float3 _S104 = surfaceNormal_0(_S100, &_S103, time_6, energy_2, halfSize_4, 1.0f, footprint_2, _S101, _S102, (&kernelContext_11)->shoreDistance_0, (&kernelContext_11)->noise_0, &roughness_0, &kernelContext_11);
                float cosI_0 = saturate(dot(dir_1, _S104));
                float k_1 = 1.0f - 1.7689001560211182f * (1.0f - cosI_0 * cosI_0);
                float transmission_0 = smoothstep(0.0f, 0.34999999403953552f, k_1) * 0.98000001907348633f;
                if(k_1 > 0.0f)
                {
                    seen_0 = refract(dir_1, - _S104, 1.3300000429153442f);
                }
                else
                {
                    seen_0 = _S83;
                }
                float3 _S105 = sampleSky_0(seen_0, L_0, (&kernelContext_11)->skyView_0, &kernelContext_11);
                float3 _S106 = (_S105 + _S93 * float3(pow(saturate(dot(seen_0, L_0)), 300.0f))  * float3(1.5f)  * _S94) * float3(transmission_0)  + light_0 * float3(0.80000001192092896f)  * float3((1.0f - transmission_0)) ;
                seesBed_0 = false;
                path_0 = t_1;
                seen_0 = _S106;
            }
            else
            {
                seesBed_0 = true;
                path_0 = _S87;
                seen_0 = _S95;
            }
        }
        else
        {
            seesBed_0 = true;
            path_0 = _S87;
            seen_0 = _S95;
        }
        if(seesBed_0)
        {
            seesBed_0 = isfinite(_S87);
        }
        else
        {
            seesBed_0 = false;
        }
        if(seesBed_0)
        {
            float _S107 = causticsAt_0(cam_0 + dir_1 * float3(_S87) , waterLevel_1, time_6, sun_1, (&kernelContext_11)->noise_0, &kernelContext_11);
            seen_0 = seen_0 * float3((1.0f + _S107 * 0.80000001192092896f)) ;
        }
        float _S108 = min(path_0, 80.0f);
        float3 _S109 = - absorption_0;
        pixelOutput_0 _S110 = { float4((seen_0 * exp(_S109 * float3(_S108) ) + light_0 * float3((1.0f - exp(-0.30000001192092896f * _S108))) ) * exp(_S109 * float3((waterLevel_1 - _S88))  * float3(0.5f) ), 1.0f) };
        return _S110;
    }
    float _S111 = dir_1.y;
    if(_S111 > -9.9999997473787516e-05f)
    {
        pixelOutput_0 _S112 = { _S81 };
        return _S112;
    }
    float _S113 = - _S111;
    if(((_S88 - (waterLevel_1 + 0.80000001192092896f)) / _S113) >= _S87)
    {
        pixelOutput_0 _S114 = { _S81 };
        return _S114;
    }
    float t_2 = (_S88 - waterLevel_1) / _S113;
    if(any((abs((cam_0 + dir_1 * float3(t_2) ).xz)) > (float2((halfSize_4 + 2.0f)) )))
    {
        pixelOutput_0 _S115 = { _S81 };
        return _S115;
    }
    t_1 = t_2;
    i_2 = int(0);
    for(;;)
    {
        if(i_2 < int(4))
        {
        }
        else
        {
            break;
        }
        WaveSample_0 _S116 = sampleWaves_0((cam_0 + dir_1 * float3(t_1) ).xz, time_6, energy_2, halfSize_4, (&kernelContext_11)->shoreDistance_0, (&kernelContext_11)->noise_0, &kernelContext_11);
        float _S117 = max((_S88 - (waterLevel_1 + _S116.height_0)) / _S113, 0.0f);
        int _S118 = i_2 + int(1);
        t_1 = _S117;
        ws_1 = _S116;
        i_2 = _S118;
    }
    float3 p_1 = cam_0 + dir_1 * float3(t_1) ;
    if(t_1 >= _S87)
    {
        seesBed_0 = true;
    }
    else
    {
        seesBed_0 = any((abs(p_1.xz)) > (float2(halfSize_4) ));
    }
    if(seesBed_0)
    {
        pixelOutput_0 _S119 = { _S81 };
        return _S119;
    }
    float2 _S120 = p_1.xz;
    float verticalDepth_0 = p_1.y - groundHeight_0(_S120, halfSize_4, cell_3, (&kernelContext_11)->waterHeightMap_0);
    float viewThickness_0 = _S87 - t_1;
    float detailFade_1 = 1.0f - smoothstep(150.0f, 700.0f, t_1);
    float footprint_3 = t_1 * footprintScale_0 / max(_S113, 0.05000000074505806f);
    WaveSample_0 _S121 = ws_1;
    float chopStrength_1 = energy_2 * (0.40000000596046448f + 0.60000002384185791f * ws_1.lakeSize_0) * smoothstep(0.0f, 1.5f, verticalDepth_0);
    float _S122 = _S82.x;
    thread WaveSample_0 _S123 = ws_1;
    thread float roughness_1;
    float3 _S124 = surfaceNormal_0(_S120, &_S123, time_6, energy_2, halfSize_4, detailFade_1, footprint_3, chopStrength_1, _S122, (&kernelContext_11)->shoreDistance_0, (&kernelContext_11)->noise_0, &roughness_1, &kernelContext_11);
    float3 V_0 = - dir_1;
    float _S125 = sunlightAt_0(p_1, L_0, (&kernelContext_11)->cloudShadow_0, &kernelContext_11);
    float _S126 = terrainSunVisibility_0(p_1, halfSize_4, cell_3, (&kernelContext_11)->terrainLighting_0, &kernelContext_11);
    float _S127 = _S125 * _S126;
    float _S128 = objectShadow_0(p_1, _S83, t_1, (&kernelContext_11)->shadowMap_0, &kernelContext_11);
    float sun_2 = _S127 * _S128;
    uint2 _S129 = uint2(clamp(_S79 + _S124.xz * float2(60.0f)  * float2(saturate(viewThickness_0 / 3.0f))  * float2((_S86 / 1600.0f)) , float2(int2(int(0)) ), size_0 - float2(1.0f) ));
    int3 _S130 = int3(uint3(_S129, 0U));
    float _S131 = viewDistance_0(float2(_S129) + float2(0.5f) , (((&kernelContext_11)->sceneDepth_0).read(vec<uint,2>(((_S130)).xy), uint(((_S130)).z)).x), size_0, &kernelContext_11);
    float3 _S132 = (((&kernelContext_11)->sceneColor_0).read(vec<uint,2>(((_S130)).xy), uint(((_S130)).z))).xyz;
    float path_1 = _S131 - t_1;
    if(path_1 <= 0.0f)
    {
        float3 _S133 = _S81.xyz;
        path_0 = viewThickness_0;
        seen_0 = _S133;
    }
    else
    {
        path_0 = path_1;
        seen_0 = _S132;
    }
    float _S134 = min(path_0, 80.0f);
    if(isfinite(_S87))
    {
        float _S135 = causticsAt_0(cam_0 + dir_1 * float3(_S87) , waterLevel_1, time_6, sun_2, (&kernelContext_11)->noise_0, &kernelContext_11);
        seen_0 = seen_0 * float3((1.0f + _S135 * 0.80000001192092896f)) ;
    }
    float turbidity_0 = saturate((((&kernelContext_11)->noise_0).sample(((&kernelContext_11)->linearRepeat_0), (float3((_S120 + float2(0.92000001668930054f, 0.38999998569488525f) * float2(time_6)  * float2(0.40000000596046448f) ) / float2(50.0f) , 0.18000000715255737f)), level((0.0f)))).y * 0.5f - 0.15000000596046448f + smoothstep(-0.5f, 2.0f, ws_1.shore_0) * (1.0f - smoothstep(4.0f, 14.0f, ws_1.shore_0)) * _S121.lakeSize_0 * energy_2 * 0.60000002384185791f + _S122 * 0.40000000596046448f);
    float4 _S136 = (&kernelContext_11)->uniforms_0->sunColor_0;
    float3 _S137 = (&kernelContext_11)->uniforms_0->sunColor_0.xyz;
    float3 _S138 = float3(sun_2) ;
    float3 _S139 = _S137 * _S138;
    float3 underwater_0 = seen_0 * exp(- absorption_0 * float3(_S134)  * float3((1.0f + turbidity_0)) ) + mix(mix(waterGlow_0, float3(0.0099999997764825821f, 0.039999999105930328f, 0.02500000037252903f), float3((saturate(((((&kernelContext_11)->noise_0).sample(((&kernelContext_11)->linearRepeat_0), (float3(_S120 / float2(90.0f) , 0.51999998092651367f)), level((0.0f)))).x - 0.60000002384185791f) / 0.30000001192092896f) * 0.69999998807907104f)) ), float3(0.029999999329447746f, 0.032000001519918442f, 0.019999999552965164f), float3((turbidity_0 * 0.5f)) ) * (_S139 * float3(0.34999999403953552f)  + _S84 * float3((1.5707963705062866f * ambient_0))  + float3((flash_0 * 8.0f)) ) * float3((1.0f - exp(- (0.30000001192092896f * (1.0f + 2.0f * turbidity_0)) * _S134))) ;
    float3 _S140 = reflect(dir_1, _S124);
    thread float3 R_0 = _S140;
    R_0.y = abs(_S140.y);
    float3 _S141 = sampleSky_0(normalize(float3(R_0.x, max(R_0.y, 0.0099999997764825821f), R_0.z)), L_0, (&kernelContext_11)->skyView_0, &kernelContext_11);
    thread float3 hitColor_0;
    float _S142 = traceReflection_0(p_1, R_0, size_0, (&kernelContext_11)->sceneDepth_0, (&kernelContext_11)->sceneColor_0, &hitColor_0, &kernelContext_11);
    float glintPower_0 = 1.0f / (0.0020000000949949026f + roughness_1 * 4.0f);
    float _S143 = p_1.x;
    float _S144 = p_1.z;
    float3 color_0 = mix(_S81.xyz, mix(mix(underwater_0, mix(_S141, hitColor_0, float3(_S142) ), float3((0.019999999552965164f + 0.98000001907348633f * pow(1.0f - saturate(dot(_S124, V_0)), 5.0f))) ) + _S137 * float3(pow(saturate(dot(_S124, normalize(L_0 + V_0))), glintPower_0))  * float3(((glintPower_0 + 8.0f) / 25.132741928100586f))  * float3(0.05000000074505806f)  * _S138 * float3((1.0f - _S142)) , float3(0.25464791059494019f)  * (_S139 * float3(saturate(L_0.y))  + _S84 * float3((3.1415927410125732f * ambient_0))  + float3((flash_0 * 10.0f)) ), float3(saturate(((smoothstep(0.80000001192092896f, 0.97000002861022949f, ws_1.crest_0) * (smoothstep(-0.5f, 1.5f, ws_1.shore_0) * (1.0f - smoothstep(4.0f, 9.0f, ws_1.shore_0))) + exp(- fract(ws_1.phase_0 / 6.2831854820251465f) * 6.0f) * smoothstep(-1.0f, 1.0f, ws_1.shore_0) * (1.0f - smoothstep(6.0f, 12.0f, ws_1.shore_0)) * 0.69999998807907104f) * smoothstep(0.25f, 0.85000002384185791f, ws_1.sets_0) + (1.0f - smoothstep(0.019999999552965164f, 0.11999999731779099f, verticalDepth_0)) * (1.0f - smoothstep(2.0f, 5.0f, ws_1.shore_0))) * _S121.lakeSize_0 * saturate(energy_2) * detailFade_1 * 1.5f - (1.0f - ((((&kernelContext_11)->noise_0).sample(((&kernelContext_11)->linearRepeat_0), (float3(_S120 * float2(0.34999999403953552f)  + float2(time_6 * 0.05000000074505806f, 0.0f), time_6 * 0.019999999552965164f)), level((0.0f)))).y * 0.60000002384185791f + (((&kernelContext_11)->noise_0).sample(((&kernelContext_11)->linearRepeat_0), (float3(float2(_S143 * 0.60000002384185791f + _S144 * 0.80000001192092896f, - _S143 * 0.80000001192092896f + _S144 * 0.60000002384185791f) * float2(0.12999999523162842f) , 0.69999998807907104f + time_6 * 0.013000000268220901f)), level((0.0f)))).y * 0.40000000596046448f)) * 1.2000000476837158f)) ), float3(smoothstep(0.0f, 0.039999999105930328f, verticalDepth_0)) );
    float3 _S145 = sampleSky_0(normalize(float3(dir_1.x, max(_S111, 0.029999999329447746f), dir_1.z)), L_0, (&kernelContext_11)->skyView_0, &kernelContext_11);
    pixelOutput_0 _S146 = { float4(mix(color_0, _S145, float3((1.0f - exp(- t_1 * _S136.w))) ), 1.0f) };
    return _S146;
}
} // namespace water_fragment
