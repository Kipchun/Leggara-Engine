// Generated from Shaders/Clouds.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace generate_cloud_noise {
int3 wrapCell_0(int3 c_0, int period_0)
{
    int3 _S1 = int3(period_0) ;
    int3 _S2 = c_0 % _S1;
    int3 _S3 = (_S2 + _S1) % _S1;
    return _S3;
}

uint3 pcg3d_0(uint3 v_0)
{
    uint3 _S4 = v_0 * uint3(1664525U)  + uint3(1013904223U) ;
    thread uint3 _S5 = _S4;
    _S5.x = _S5.x + _S4.y * _S4.z;
    _S5.y = _S5.y + _S5.z * _S5.x;
    _S5.z = _S5.z + _S5.x * _S5.y;
    uint3 _S6 = _S5 ^ (_S5 >> (uint3(16U) ));
    _S5 = _S6;
    _S5.x = _S5.x + _S6.y * _S6.z;
    _S5.y = _S5.y + _S5.z * _S5.x;
    _S5.z = _S5.z + _S5.x * _S5.y;
    return _S5;
}

float3 hash33_0(int3 c_1)
{
    return float3(pcg3d_0((as_type<uint3>((c_1))))) * float3(2.32830643653869629e-10f) ;
}

float cornerDot_0(int3 cell_0, int3 offset_0, float3 f_0, int period_1)
{
    int3 _S7 = wrapCell_0(cell_0 + offset_0, period_1);
    return dot(normalize(hash33_0(_S7) * float3(2.0f)  - float3(1.0f)  + float3(9.99999997475242708e-07f) ), f_0 - float3(offset_0));
}

float periodicGradientNoise_0(float3 p_0, int period_2)
{
    float3 i_0 = floor(p_0);
    float3 f_1 = p_0 - i_0;
    float3 u_0 = f_1 * f_1 * f_1 * (f_1 * (f_1 * float3(6.0f)  - float3(15.0f) ) + float3(10.0f) );
    int3 _S8 = int3(i_0);
    float _S9 = cornerDot_0(_S8, int3(int(0), int(0), int(0)), f_1, period_2);
    float _S10 = cornerDot_0(_S8, int3(int(1), int(0), int(0)), f_1, period_2);
    float _S11 = u_0.x;
    float x00_0 = mix(_S9, _S10, _S11);
    float _S12 = cornerDot_0(_S8, int3(int(0), int(1), int(0)), f_1, period_2);
    float _S13 = cornerDot_0(_S8, int3(int(1), int(1), int(0)), f_1, period_2);
    float x10_0 = mix(_S12, _S13, _S11);
    float _S14 = cornerDot_0(_S8, int3(int(0), int(0), int(1)), f_1, period_2);
    float _S15 = cornerDot_0(_S8, int3(int(1), int(0), int(1)), f_1, period_2);
    float x01_0 = mix(_S14, _S15, _S11);
    float _S16 = cornerDot_0(_S8, int3(int(0), int(1), int(1)), f_1, period_2);
    float _S17 = cornerDot_0(_S8, int3(int(1), int(1), int(1)), f_1, period_2);
    float _S18 = u_0.y;
    return mix(mix(x00_0, x10_0, _S18), mix(x01_0, mix(_S16, _S17, _S11), _S18), u_0.z);
}

float periodicWorley_0(float3 p_1, int period_3)
{
    float3 i_1 = floor(p_1);
    float3 _S19 = p_1 - i_1;
    int3 _S20 = int3(i_1);
    float minDist_0 = 1.0f;
    int z_0 = int(-1);
    for(;;)
    {
        if(z_0 <= int(1))
        {
        }
        else
        {
            break;
        }
        int y_0 = int(-1);
        for(;;)
        {
            if(y_0 <= int(1))
            {
            }
            else
            {
                break;
            }
            float minDist_1 = minDist_0;
            int x_0 = int(-1);
            for(;;)
            {
                if(x_0 <= int(1))
                {
                }
                else
                {
                    break;
                }
                int3 o_0 = int3(x_0, y_0, z_0);
                float3 _S21 = float3(o_0);
                int3 _S22 = wrapCell_0(_S20 + o_0, period_3);
                float _S23 = min(minDist_1, length(_S21 + hash33_0(_S22) - _S19));
                int _S24 = x_0 + int(1);
                minDist_1 = _S23;
                x_0 = _S24;
            }
            int _S25 = y_0 + int(1);
            minDist_0 = minDist_1;
            y_0 = _S25;
        }
        z_0 = z_0 + int(1);
    }
    return 1.0f - minDist_0;
}

float worleyFbm_0(float3 uvw_0, int period_4)
{
    float3 _S26 = uvw_0 * float3(float(period_4)) ;
    float _S27 = periodicWorley_0(_S26, period_4);
    float _S28 = _S27 * 0.625f;
    float _S29 = periodicWorley_0(_S26 * float3(2.0f) , period_4 * int(2));
    float _S30 = _S28 + _S29 * 0.25f;
    float _S31 = periodicWorley_0(_S26 * float3(4.0f) , period_4 * int(4));
    return _S30 + _S31 * 0.125f;
}

struct KernelContext_0
{
    texture3d<float, access::write> noiseOut_0;
};

[[kernel]] void generate_cloud_noise(uint3 gid_0 [[thread_position_in_grid]], texture3d<float, access::write> noiseOut_1 [[texture(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->noiseOut_0 = noiseOut_1;
    thread uint size_0;
    thread uint sizeY_0;
    thread uint sizeZ_0;
    (*((&size_0)) = (noiseOut_1).get_width(0)),(*((&sizeY_0)) = (noiseOut_1).get_height(0)),(*((&sizeZ_0)) = (noiseOut_1).get_depth(0));
    if(any(gid_0 >= (uint3(size_0) )))
    {
        return;
    }
    float3 uvw_1 = (float3(gid_0) + float3(0.5f) ) / float3(float(size_0)) ;
    int o_1 = int(0);
    float amp_0 = 0.5f;
    int period_5 = int(4);
    float perlin_0 = 0.0f;
    for(;;)
    {
        if(o_1 < int(5))
        {
        }
        else
        {
            break;
        }
        float _S32 = periodicGradientNoise_0(uvw_1 * float3(float(period_5)) , period_5);
        float perlin_1 = perlin_0 + amp_0 * _S32;
        float amp_1 = amp_0 * 0.5f;
        int period_6 = period_5 * int(2);
        o_1 = o_1 + int(1);
        amp_0 = amp_1;
        period_5 = period_6;
        perlin_0 = perlin_1;
    }
    float perlin_2 = saturate(perlin_0 * 1.2000000476837158f + 0.5f);
    float worley_0 = worleyFbm_0(uvw_1, int(4));
    float shape_0 = worley_0 + perlin_2 * (1.0f - worley_0);
    float detail_0 = worleyFbm_0(uvw_1, int(8));
    (&kernelContext_0)->noiseOut_0.write(float4(shape_0, detail_0, 0.0f, 1.0f),gid_0);
    return;
}
} // namespace generate_cloud_noise

namespace fullscreen_vertex {
struct fullscreen_vertex_Result_0
{
    float4 position_0 [[position]];
    float2 uv_0 [[user(_SLANG_ATTR)]];
};

struct FullscreenOut_0
{
    float4 position_1;
    float2 uv_1;
};

[[vertex]] fullscreen_vertex_Result_0 fullscreen_vertex(uint vid_0 [[vertex_id]])
{
    float _S1 = float((vid_0 << 1U) & 2U);
    float _S2 = float(vid_0 & 2U);
    thread FullscreenOut_0 o_0;
    (&o_0)->position_1 = float4(float2(_S1, _S2) * float2(2.0f)  - float2(1.0f) , 0.0f, 1.0f);
    (&o_0)->uv_1 = float2(_S1, 1.0f - _S2);
    thread fullscreen_vertex_Result_0 _S3;
    (&_S3)->position_0 = o_0.position_1;
    (&_S3)->uv_0 = o_0.uv_1;
    return _S3;
}
} // namespace fullscreen_vertex

namespace clouds_fragment {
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

struct CloudUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 invViewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 layer_0;
    float4 targetInfo_0;
    float4 weather_0;
    float4 flashPosition_0;
    float4 sunColor_0;
    float4 terrain_0;
};

struct KernelContext_0
{
    CloudUniforms_natural_0 constant* uniforms_0;
    texture2d<float, access::sample> sceneDepth_0;
    sampler skySampler_0;
    texture2d<float, access::sample> skyView_0;
    sampler linearRepeat_0;
    texture3d<float, access::sample> noise_0;
    sampler linearClamp_0;
    texture2d<float, access::sample> cloudShadow_0;
    texture2d<float, access::sample> terrainLighting_0;
};

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_0)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_0->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

struct MarchResult_0
{
    float3 light_0;
    float transmittance_0;
};

MarchResult_0 MarchResult_x24init_0(float3 light_1, float transmittance_1)
{
    thread MarchResult_0 _S1;
    (&_S1)->light_0 = light_1;
    (&_S1)->transmittance_0 = transmittance_1;
    return _S1;
}

bool intersectSlab_0(float3 cam_0, float3 dir_1, float lo_0, float hi_0, float thread* tEnter_0, float thread* tExit_0)
{
    *tEnter_0 = 0.0f;
    *tExit_0 = 0.0f;
    float _S2 = dir_1.y;
    if((abs(_S2)) < 9.9999997473787516e-05f)
    {
        float _S3 = cam_0.y;
        bool _S4;
        if(_S3 < lo_0)
        {
            _S4 = true;
        }
        else
        {
            _S4 = _S3 > hi_0;
        }
        if(_S4)
        {
            return false;
        }
        *tEnter_0 = 0.0f;
        *tExit_0 = (as_type<float>((2139095040U)));
        return true;
    }
    float _S5 = cam_0.y;
    float t0_0 = (lo_0 - _S5) / _S2;
    float t1_0 = (hi_0 - _S5) / _S2;
    *tEnter_0 = max(min(t0_0, t1_0), 0.0f);
    float _S6 = max(t0_0, t1_0);
    *tExit_0 = _S6;
    return _S6 > (*tEnter_0);
}

float henyeyGreenstein_0(float cosTheta_0, float g_0)
{
    float g2_0 = g_0 * g_0;
    return (1.0f - g2_0) / (12.566370964050293f * pow(1.0f + g2_0 - 2.0f * g_0 * cosTheta_0, 1.5f));
}

float remapClamped_0(float x_0, float a_0, float b_0)
{
    return saturate((x_0 - a_0) / (b_0 - a_0));
}

uint2 textureSize_1(texture2d<float, access::sample> t_1)
{
    thread uint w_1;
    thread uint h_1;
    (*((&w_1)) = (t_1).get_width(0)),(*((&h_1)) = (t_1).get_height(0));
    return uint2(w_1, h_1);
}

float terrainSunVisibility_0(float3 p_0, float halfSize_0, float cell_0, texture2d<float, access::sample> lighting_0, KernelContext_0 thread* kernelContext_1)
{
    float2 uv_0 = ((p_0.xz + float2(halfSize_0) ) / float2(cell_0)  + float2(0.5f) ) / float2(float(textureSize_1(lighting_0).x)) ;
    bool _S7;
    if(any(uv_0 < (float2(0.0f) )))
    {
        _S7 = true;
    }
    else
    {
        _S7 = any(uv_0 > (float2(1.0f) ));
    }
    if(_S7)
    {
        return 1.0f;
    }
    float2 sh_0 = ((lighting_0).sample((kernelContext_1->linearClamp_0), (uv_0), level((0.0f)))).xy;
    return saturate((p_0.y - sh_0.x) / (1.0f + sh_0.y * 0.029999999329447746f) + 0.5f);
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float2 uv_1 [[user(_SLANG_ATTR)]];
};

float cloudDensity_0(float3 _S8, texture3d<float, access::sample> _S9, bool _S10, KernelContext_0 thread* kernelContext_2)
{
    float bottom_0 = kernelContext_2->uniforms_0->layer_0.x;
    float h_2 = saturate((_S8.y - bottom_0) / (kernelContext_2->uniforms_0->layer_0.y - bottom_0));
    float3 q_0 = _S8 + float3(14.0f, 0.0f, 6.0f) * float3(kernelContext_2->uniforms_0->layer_0.w) ;
    float base_0 = remapClamped_0(remapClamped_0(((_S9).sample((kernelContext_2->linearRepeat_0), (q_0 * float3(0.00041666667675599456f, 0.00083333335351198912f, 0.00041666667675599456f)), level((0.0f)))).x, 0.62000000476837158f, 0.94999998807907104f) * (smoothstep(0.0f, 0.10000000149011612f, h_2) * (1.0f - smoothstep(0.34999999403953552f, 1.0f, h_2))), 1.0f - kernelContext_2->uniforms_0->layer_0.z, 1.0f);
    bool _S11;
    if(base_0 <= 0.0f)
    {
        _S11 = true;
    }
    else
    {
        _S11 = !_S10;
    }
    if(_S11)
    {
        return base_0;
    }
    return remapClamped_0(base_0, ((_S9).sample((kernelContext_2->linearRepeat_0), (q_0 * float3(0.0023809524718672037f)  + float3(0.31000000238418579f, 0.17000000178813934f, 0.73000001907348633f)), level((0.0f)))).y * 0.44999998807907104f, 1.0f);
}

MarchResult_0 marchClouds_0(float3 _S12, float3 _S13, float _S14, float _S15, float _S16, texture3d<float, access::sample> _S17, float3 _S18, float3 _S19, KernelContext_0 thread* kernelContext_3)
{
    float3 _S20 = float3(0.75f, 0.80000001192092896f, 1.0f);
    float4 _S21 = kernelContext_3->uniforms_0->weather_0;
    float _S22 = 0.05000000074505806f * kernelContext_3->uniforms_0->weather_0.z;
    float _S23 = kernelContext_3->uniforms_0->weather_0.y;
    float _S24 = kernelContext_3->uniforms_0->layer_0.x;
    float _S25 = kernelContext_3->uniforms_0->layer_0.y;
    float dt_0 = (_S15 - _S14) / 44.0f;
    float _S26 = _S14 + dt_0 * _S16;
    float3 L_0 = normalize(kernelContext_3->uniforms_0->sunDirection_0.xyz);
    float cosTheta_1 = dot(_S13, L_0);
    float _S27 = mix(henyeyGreenstein_0(cosTheta_1, 0.60000002384185791f), henyeyGreenstein_0(cosTheta_1, -0.25f), 0.34999999403953552f);
    thread MarchResult_0 r_0 = MarchResult_x24init_0(float3(0.0f) , 1.0f);
    int i_0 = int(0);
    float t_2 = _S26;
    for(;;)
    {
        if(i_0 < int(44))
        {
        }
        else
        {
            break;
        }
        float3 p_1 = _S12 + _S13 * float3(t_2) ;
        float _S28 = cloudDensity_0(p_1, _S17, true, kernelContext_3);
        if(_S28 > 0.0010000000474974513f)
        {
            int j_0 = int(0);
            float stepLength_0 = 20.0f;
            float3 lp_0 = p_1;
            float opticalDepth_0 = 0.0f;
            for(;;)
            {
                if(j_0 < int(5))
                {
                }
                else
                {
                    break;
                }
                float3 lp_1 = lp_0 + L_0 * float3(stepLength_0) ;
                float _S29 = cloudDensity_0(lp_1, _S17, false, kernelContext_3);
                float opticalDepth_1 = opticalDepth_0 + _S29 * stepLength_0;
                float stepLength_1 = stepLength_0 * 1.75f;
                j_0 = j_0 + int(1);
                stepLength_0 = stepLength_1;
                lp_0 = lp_1;
                opticalDepth_0 = opticalDepth_1;
            }
            float _S30 = - _S22 * opticalDepth_0;
            float stepT_0 = exp(- _S28 * _S22 * dt_0);
            (&r_0)->light_0 = (&r_0)->light_0 + float3((&r_0)->transmittance_0)  * ((kernelContext_3->uniforms_0->sunColor_0.xyz * float3(max(exp(_S30), 0.69999998807907104f * exp(_S30 * 0.25f)))  * float3(_S27)  * float3(2.0f)  + mix(_S19 * float3(0.5f) , _S18, float3(saturate((p_1.y - _S24) / (_S25 - _S24))) ) * float3(1.2000000476837158f) ) * float3(_S23)  + _S20 * float3(_S21.w)  * float3(12.0f)  * float3(exp(- distance(p_1, kernelContext_3->uniforms_0->flashPosition_0.xyz) / 220.0f)) ) * float3((1.0f - stepT_0)) ;
            float _S31 = (&r_0)->transmittance_0 * stepT_0;
            (&r_0)->transmittance_0 = _S31;
            if(_S31 < 0.0099999997764825821f)
            {
                break;
            }
        }
        float t_3 = t_2 + dt_0;
        i_0 = i_0 + int(1);
        t_2 = t_3;
    }
    return r_0;
}

MarchResult_0 marchLowerAir_0(float3 _S32, float3 _S33, float _S34, float _S35, float _S36, texture2d<float, access::sample> _S37, texture2d<float, access::sample> _S38, float3 _S39, KernelContext_0 thread* kernelContext_4)
{
    float rain_0 = kernelContext_4->uniforms_0->weather_0.x;
    float4 _S40 = kernelContext_4->uniforms_0->sunColor_0;
    float _S41 = kernelContext_4->uniforms_0->sunColor_0.w;
    float3 L_1 = normalize(kernelContext_4->uniforms_0->sunDirection_0.xyz);
    float3 _S42 = float3(kernelContext_4->uniforms_0->weather_0.y) ;
    float3 _S43 = _S39 * float3(0.69999998807907104f)  * _S42 + float3(0.69999998807907104f, 0.75f, 1.0f) * float3(kernelContext_4->uniforms_0->weather_0.w)  * float3(3.0f) ;
    float shaftPhase_0 = henyeyGreenstein_0(dot(_S33, L_1), 0.75f);
    float shaftWeight_0 = smoothstep(0.029999999329447746f, 0.059999998658895493f, shaftPhase_0);
    bool shafts_0 = shaftWeight_0 > 0.0f;
    bool _S44;
    if(!shafts_0)
    {
        _S44 = rain_0 <= 0.0f;
    }
    else
    {
        _S44 = false;
    }
    if(_S44)
    {
        return MarchResult_x24init_0(float3(0.0f) , 1.0f);
    }
    float4 _S45 = kernelContext_4->uniforms_0->terrain_0;
    float3 _S46 = _S40.xyz * float3(shaftPhase_0)  * float3(shaftWeight_0)  * float3(kernelContext_4->uniforms_0->terrain_0.z)  * _S42;
    int steps_0;
    if(shafts_0)
    {
        steps_0 = int(10);
    }
    else
    {
        steps_0 = int(8);
    }
    float _S47 = (_S35 - _S34) / float(steps_0);
    thread MarchResult_0 r_1 = MarchResult_x24init_0(float3(0.0f) , 1.0f);
    int i_1 = int(0);
    for(;;)
    {
        if(i_1 < steps_0)
        {
        }
        else
        {
            break;
        }
        float3 p_2 = _S32 + _S33 * float3((_S34 + (float(i_1) + _S36) * _S47)) ;
        if(shafts_0)
        {
            float _S48 = p_2.y;
            float _S49 = ((_S37).sample((kernelContext_4->linearClamp_0), ((p_2.xz - L_1.xz * float2((_S48 / L_1.y)) ) / float2((2.0f * _S41))  + float2(0.5f) ), level((0.0f)))).x;
            float _S50 = terrainSunVisibility_0(p_2, _S45.x, _S45.y, _S38, kernelContext_4);
            (&r_1)->light_0 = (&r_1)->light_0 + float3((&r_1)->transmittance_0)  * _S46 * float3((_S49 * _S50))  * float3(exp(- max(_S48, 0.0f) / 400.0f))  * float3(_S47) ;
        }
        if(rain_0 > 0.0f)
        {
            float2 uv_2 = (p_2.xz - L_1.xz * float2((kernelContext_4->uniforms_0->layer_0.x / L_1.y)) ) / float2((2.0f * _S41))  + float2(0.5f) ;
            if(all(uv_2 >= (float2(0.0f) )))
            {
                _S44 = all(uv_2 <= (float2(1.0f) ));
            }
            else
            {
                _S44 = false;
            }
            if(_S44)
            {
                float stepT_1 = exp(- (rain_0 * smoothstep(0.30000001192092896f, 0.89999997615814209f, 1.0f - ((_S37).sample((kernelContext_4->linearClamp_0), (uv_2), level((0.0f)))).x)) * 0.0030000000260770321f * _S47);
                (&r_1)->light_0 = (&r_1)->light_0 + float3((&r_1)->transmittance_0)  * _S43 * float3((1.0f - stepT_1)) ;
                (&r_1)->transmittance_0 = (&r_1)->transmittance_0 * stepT_1;
            }
        }
        i_1 = i_1 + int(1);
    }
    return r_1;
}

[[fragment]] pixelOutput_0 clouds_fragment(pixelInput_0 _S51 [[stage_in]], float4 position_0 [[position]], CloudUniforms_natural_0 constant* uniforms_1 [[buffer(0)]], texture2d<float, access::sample> sceneDepth_1 [[texture(1)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> skyView_2 [[texture(3)]], sampler linearRepeat_1 [[sampler(1)]], texture3d<float, access::sample> noise_1 [[texture(0)]], sampler linearClamp_1 [[sampler(0)]], texture2d<float, access::sample> cloudShadow_1 [[texture(2)]], texture2d<float, access::sample> terrainLighting_1 [[texture(4)]])
{
    thread KernelContext_0 kernelContext_5;
    (&kernelContext_5)->uniforms_0 = uniforms_1;
    (&kernelContext_5)->sceneDepth_0 = sceneDepth_1;
    (&kernelContext_5)->skySampler_0 = skySampler_1;
    (&kernelContext_5)->skyView_0 = skyView_2;
    (&kernelContext_5)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_5)->noise_0 = noise_1;
    (&kernelContext_5)->linearClamp_0 = linearClamp_1;
    (&kernelContext_5)->cloudShadow_0 = cloudShadow_1;
    (&kernelContext_5)->terrainLighting_0 = terrainLighting_1;
    float2 pixel_0 = position_0.xy;
    float2 uv_3 = pixel_0 / uniforms_1->targetInfo_0.xy;
    float2 ndc_0 = float2(uv_3.x * 2.0f - 1.0f, 1.0f - uv_3.y * 2.0f);
    float3 cam_1 = uniforms_1->cameraPosition_0.xyz;
    matrix<float,int(4),int(4)>  _S52 = matrix<float,int(4),int(4)> (uniforms_1->invViewProjection_0.data_0[int(0)][int(0)], uniforms_1->invViewProjection_0.data_0[int(1)][int(0)], uniforms_1->invViewProjection_0.data_0[int(2)][int(0)], uniforms_1->invViewProjection_0.data_0[int(3)][int(0)], uniforms_1->invViewProjection_0.data_0[int(0)][int(1)], uniforms_1->invViewProjection_0.data_0[int(1)][int(1)], uniforms_1->invViewProjection_0.data_0[int(2)][int(1)], uniforms_1->invViewProjection_0.data_0[int(3)][int(1)], uniforms_1->invViewProjection_0.data_0[int(0)][int(2)], uniforms_1->invViewProjection_0.data_0[int(1)][int(2)], uniforms_1->invViewProjection_0.data_0[int(2)][int(2)], uniforms_1->invViewProjection_0.data_0[int(3)][int(2)], uniforms_1->invViewProjection_0.data_0[int(0)][int(3)], uniforms_1->invViewProjection_0.data_0[int(1)][int(3)], uniforms_1->invViewProjection_0.data_0[int(2)][int(3)], uniforms_1->invViewProjection_0.data_0[int(3)][int(3)]);
    float4 farPoint_0 = (((float4(ndc_0, 1.0f, 1.0f)) * (_S52)));
    float3 dir_2 = normalize(farPoint_0.xyz / float3(farPoint_0.w)  - cam_1);
    int3 _S53 = int3(uint3(min(uint2(pixel_0 * uniforms_1->targetInfo_0.zw), textureSize_0(sceneDepth_1) - uint2(1U) ), 0U));
    float _S54 = ((sceneDepth_1).read(vec<uint,2>(((_S53)).xy), uint(((_S53)).z)).x);
    float sceneDist_0;
    if(_S54 < 1.0f)
    {
        float4 w_2 = (((float4(ndc_0, _S54, 1.0f)) * (_S52)));
        sceneDist_0 = distance(w_2.xyz / float3(w_2.w) , cam_1);
    }
    else
    {
        sceneDist_0 = (as_type<float>((2139095040U)));
    }
    float jitter_0 = fract(52.982917785644531f * fract(dot(pixel_0, float2(0.067110560834407806f, 0.0058371499180793762f))) + (&kernelContext_5)->uniforms_0->terrain_0.w * 0.6180340051651001f);
    float hazeDensity_0 = (&kernelContext_5)->uniforms_0->flashPosition_0.w;
    float3 Lsun_0 = normalize((&kernelContext_5)->uniforms_0->sunDirection_0.xyz);
    float3 _S55 = sampleSky_0(float3(0.0f, 1.0f, 0.0f), Lsun_0, (&kernelContext_5)->skyView_0, &kernelContext_5);
    float _S56 = dir_2.x;
    float _S57 = dir_2.z;
    float3 _S58 = sampleSky_0(normalize(float3(_S56, 0.05000000074505806f, _S57) + float3(9.9999997473787516e-05f) ), Lsun_0, (&kernelContext_5)->skyView_0, &kernelContext_5);
    float3 _S59 = sampleSky_0(normalize(float3(_S56, max(dir_2.y, 0.029999999329447746f), _S57)), Lsun_0, (&kernelContext_5)->skyView_0, &kernelContext_5);
    MarchResult_0 _S60 = MarchResult_x24init_0(float3(0.0f) , 1.0f);
    thread MarchResult_0 clouds_0 = _S60;
    float _S61 = (&kernelContext_5)->uniforms_0->layer_0.x;
    thread float tEnter_1;
    thread float tExit_1;
    bool _S62 = intersectSlab_0(cam_1, dir_2, _S61, (&kernelContext_5)->uniforms_0->layer_0.y, &tEnter_1, &tExit_1);
    if(_S62)
    {
        float _S63 = min(min(tExit_1, sceneDist_0), tEnter_1 + 3500.0f);
        tExit_1 = _S63;
        if(_S63 > tEnter_1)
        {
            MarchResult_0 _S64 = marchClouds_0(cam_1, dir_2, tEnter_1, tExit_1, jitter_0, (&kernelContext_5)->noise_0, _S55, _S58, &kernelContext_5);
            clouds_0 = _S64;
            (&clouds_0)->light_0 = mix((&clouds_0)->light_0, _S59 * float3((1.0f - (&clouds_0)->transmittance_0)) , float3((1.0f - exp(- tEnter_1 * hazeDensity_0))) );
        }
    }
    bool _S65 = intersectSlab_0(cam_1, dir_2, 0.0f, _S61, &tEnter_1, &tExit_1);
    MarchResult_0 rain_1;
    if(_S65)
    {
        float _S66 = min(min(tExit_1, sceneDist_0), tEnter_1 + 3500.0f);
        tExit_1 = _S66;
        if(_S66 > tEnter_1)
        {
            MarchResult_0 _S67 = marchLowerAir_0(cam_1, dir_2, tEnter_1, tExit_1, jitter_0, (&kernelContext_5)->cloudShadow_0, (&kernelContext_5)->terrainLighting_0, _S58, &kernelContext_5);
            rain_1 = _S67;
        }
        else
        {
            rain_1 = _S60;
        }
    }
    else
    {
        rain_1 = _S60;
    }
    bool cloudsFirst_0 = (cam_1.y) >= _S61;
    MarchResult_0 front_0;
    if(cloudsFirst_0)
    {
        front_0 = clouds_0;
    }
    else
    {
        front_0 = rain_1;
    }
    MarchResult_0 back_0;
    if(cloudsFirst_0)
    {
        back_0 = rain_1;
    }
    else
    {
        back_0 = clouds_0;
    }
    pixelOutput_0 _S68 = { float4(front_0.light_0 + float3(front_0.transmittance_0)  * back_0.light_0, front_0.transmittance_0 * back_0.transmittance_0) };
    return _S68;
}
} // namespace clouds_fragment

namespace cloud_shadow_map {
uint2 textureSize_0(texture2d<float, access::write> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float remapClamped_0(float x_0, float a_0, float b_0)
{
    return saturate((x_0 - a_0) / (b_0 - a_0));
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct CloudUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 invViewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 layer_0;
    float4 targetInfo_0;
    float4 weather_0;
    float4 flashPosition_0;
    float4 sunColor_0;
    float4 terrain_0;
};

struct KernelContext_0
{
    CloudUniforms_natural_0 constant* uniforms_0;
    texture2d<float, access::write> shadowOut_0;
    sampler linearRepeat_0;
    texture3d<float, access::sample> shadowNoise_0;
};

float cloudDensity_0(float3 _S1, texture3d<float, access::sample> _S2, bool _S3, KernelContext_0 thread* kernelContext_0)
{
    float bottom_0 = kernelContext_0->uniforms_0->layer_0.x;
    float h_1 = saturate((_S1.y - bottom_0) / (kernelContext_0->uniforms_0->layer_0.y - bottom_0));
    float3 q_0 = _S1 + float3(14.0f, 0.0f, 6.0f) * float3(kernelContext_0->uniforms_0->layer_0.w) ;
    float base_0 = remapClamped_0(remapClamped_0(((_S2).sample((kernelContext_0->linearRepeat_0), (q_0 * float3(0.00041666667675599456f, 0.00083333335351198912f, 0.00041666667675599456f)), level((0.0f)))).x, 0.62000000476837158f, 0.94999998807907104f) * (smoothstep(0.0f, 0.10000000149011612f, h_1) * (1.0f - smoothstep(0.34999999403953552f, 1.0f, h_1))), 1.0f - kernelContext_0->uniforms_0->layer_0.z, 1.0f);
    bool _S4;
    if(base_0 <= 0.0f)
    {
        _S4 = true;
    }
    else
    {
        _S4 = !_S3;
    }
    if(_S4)
    {
        return base_0;
    }
    return remapClamped_0(base_0, ((_S2).sample((kernelContext_0->linearRepeat_0), (q_0 * float3(0.0023809524718672037f)  + float3(0.31000000238418579f, 0.17000000178813934f, 0.73000001907348633f)), level((0.0f)))).y * 0.44999998807907104f, 1.0f);
}

[[kernel]] void cloud_shadow_map(uint3 gid_0 [[thread_position_in_grid]], CloudUniforms_natural_0 constant* uniforms_1 [[buffer(0)]], texture2d<float, access::write> shadowOut_1 [[texture(0)]], sampler linearRepeat_1 [[sampler(1)]], texture3d<float, access::sample> shadowNoise_1 [[texture(1)]])
{
    thread KernelContext_0 kernelContext_1;
    (&kernelContext_1)->uniforms_0 = uniforms_1;
    (&kernelContext_1)->shadowOut_0 = shadowOut_1;
    (&kernelContext_1)->linearRepeat_0 = linearRepeat_1;
    (&kernelContext_1)->shadowNoise_0 = shadowNoise_1;
    uint2 gid_1 = gid_0.xy;
    uint2 size_0 = textureSize_0(shadowOut_1);
    bool _S5;
    if((gid_1.x) >= (size_0.x))
    {
        _S5 = true;
    }
    else
    {
        _S5 = (gid_1.y) >= (size_0.y);
    }
    if(_S5)
    {
        return;
    }
    float2 xz_0 = ((float2(gid_1) + float2(0.5f) ) / float2(size_0) * float2(2.0f)  - float2(1.0f) ) * float2((&kernelContext_1)->uniforms_0->sunColor_0.w) ;
    float3 L_0 = normalize((&kernelContext_1)->uniforms_0->sunDirection_0.xyz);
    float3 _S6 = float3(xz_0.x, 0.0f, xz_0.y);
    float _S7 = L_0.y;
    float tEnter_0 = (&kernelContext_1)->uniforms_0->layer_0.x / _S7;
    float _S8 = ((&kernelContext_1)->uniforms_0->layer_0.y / _S7 - tEnter_0) / 16.0f;
    int i_0 = int(0);
    float opticalDepth_0 = 0.0f;
    for(;;)
    {
        if(i_0 < int(16))
        {
        }
        else
        {
            break;
        }
        float _S9 = cloudDensity_0(_S6 + L_0 * float3((tEnter_0 + (float(i_0) + 0.5f) * _S8)) , (&kernelContext_1)->shadowNoise_0, true, &kernelContext_1);
        float opticalDepth_1 = opticalDepth_0 + _S9 * _S8;
        i_0 = i_0 + int(1);
        opticalDepth_0 = opticalDepth_1;
    }
    (&kernelContext_1)->shadowOut_0.write(float4(exp(-0.05000000074505806f * (&kernelContext_1)->uniforms_0->weather_0.z * opticalDepth_0)) ,gid_1);
    return;
}
} // namespace cloud_shadow_map

namespace composite_fragment {
struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float2 uv_0 [[user(_SLANG_ATTR)]];
};

struct KernelContext_0
{
    texture2d<float, access::sample> clouds_0;
    sampler linearClamp_0;
};

[[fragment]] pixelOutput_0 composite_fragment(pixelInput_0 _S1 [[stage_in]], float4 position_0 [[position]], texture2d<float, access::sample> clouds_1 [[texture(0)]], sampler linearClamp_1 [[sampler(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->clouds_0 = clouds_1;
    (&kernelContext_0)->linearClamp_0 = linearClamp_1;
    pixelOutput_0 _S2 = { ((clouds_1).sample((linearClamp_1), (_S1.uv_0), level((0.0f)))) };
    return _S2;
}
} // namespace composite_fragment
