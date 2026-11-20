// Generated from Shaders/Sky.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace transmittance_lut {
float raySphere_0(float3 pos_0, float3 dir_0, float R_0, bool nearHit_0)
{
    float b_0 = dot(pos_0, dir_0);
    float disc_0 = b_0 * b_0 - (dot(pos_0, pos_0) - R_0 * R_0);
    if(disc_0 < 0.0f)
    {
        return -1.0f;
    }
    float s_0 = sqrt(disc_0);
    float _S1;
    if(nearHit_0)
    {
        _S1 = - b_0 - s_0;
    }
    else
    {
        _S1 = - b_0 + s_0;
    }
    return _S1;
}

void mediumAt_0(float height_0, float3 thread* scatterR_0, float thread* scatterM_0, float3 thread* extinction_0)
{
    float _S2 = - height_0;
    float dM_0 = exp(_S2 / 1.2000000476837158f);
    float _S3 = max(0.0f, 1.0f - abs(height_0 - 25.0f) / 15.0f);
    float3 _S4 = float3(5.8020000457763672f, 13.557999610900879f, 33.099998474121094f) * float3(0.0010000000474974513f)  * float3(exp(_S2 / 8.0f)) ;
    *scatterR_0 = _S4;
    *scatterM_0 = 0.0039960001595318317f * dM_0;
    *extinction_0 = _S4 + float3((0.0083959996700286865f * dM_0))  + float3(0.64999997615814209f, 1.8810000419616699f, 0.085000000894069672f) * float3(0.0010000000474974513f)  * float3(_S3) ;
    return;
}

struct KernelContext_0
{
    texture2d<float, access::write> lutOut_0;
};

[[kernel]] void transmittance_lut(uint3 gid_0 [[thread_position_in_grid]], texture2d<float, access::write> lutOut_1 [[texture(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->lutOut_0 = lutOut_1;
    uint2 gid_1 = gid_0.xy;
    thread uint width_0;
    thread uint height_1;
    (*((&width_0)) = (lutOut_1).get_width(0)),(*((&height_1)) = (lutOut_1).get_height(0));
    bool _S5;
    if((gid_1.x) >= width_0)
    {
        _S5 = true;
    }
    else
    {
        _S5 = (gid_1.y) >= height_1;
    }
    if(_S5)
    {
        return;
    }
    float2 uv_0 = (float2(gid_1) + float2(0.5f) ) / float2(float(width_0), float(height_1));
    float cosZ_0 = uv_0.x * 2.0f - 1.0f;
    float3 pos_1 = float3(0.0f, 6360.0f + uv_0.y * 100.0f, 0.0f);
    float3 dir_1 = float3(sqrt(max(1.0f - cosZ_0 * cosZ_0, 0.0f)), cosZ_0, 0.0f);
    if((raySphere_0(pos_1, dir_1, 6360.0f, true)) > 0.0f)
    {
        (&kernelContext_0)->lutOut_0.write(float4(0.0f) ,gid_1);
        return;
    }
    float _S6 = raySphere_0(pos_1, dir_1, 6460.0f, false) / 40.0f;
    float3 _S7 = float3(0.0f) ;
    int i_0 = int(0);
    float3 opticalDepth_0 = _S7;
    for(;;)
    {
        if(i_0 < int(40))
        {
        }
        else
        {
            break;
        }
        thread float3 sR_0;
        thread float3 ext_0;
        thread float sM_0;
        mediumAt_0(length(pos_1 + dir_1 * float3(((float(i_0) + 0.5f) * _S6)) ) - 6360.0f, &sR_0, &sM_0, &ext_0);
        float3 opticalDepth_1 = opticalDepth_0 + ext_0 * float3(_S6) ;
        i_0 = i_0 + int(1);
        opticalDepth_0 = opticalDepth_1;
    }
    (&kernelContext_0)->lutOut_0.write(float4(exp(- opticalDepth_0), 1.0f),gid_1);
    return;
}
} // namespace transmittance_lut

namespace sky_view_lut {
float raySphere_0(float3 pos_0, float3 dir_0, float R_0, bool nearHit_0)
{
    float b_0 = dot(pos_0, dir_0);
    float disc_0 = b_0 * b_0 - (dot(pos_0, pos_0) - R_0 * R_0);
    if(disc_0 < 0.0f)
    {
        return -1.0f;
    }
    float s_0 = sqrt(disc_0);
    float _S1;
    if(nearHit_0)
    {
        _S1 = - b_0 - s_0;
    }
    else
    {
        _S1 = - b_0 + s_0;
    }
    return _S1;
}

void mediumAt_0(float height_0, float3 thread* scatterR_0, float thread* scatterM_0, float3 thread* extinction_0)
{
    float _S2 = - height_0;
    float dM_0 = exp(_S2 / 1.2000000476837158f);
    float _S3 = max(0.0f, 1.0f - abs(height_0 - 25.0f) / 15.0f);
    float3 _S4 = float3(5.8020000457763672f, 13.557999610900879f, 33.099998474121094f) * float3(0.0010000000474974513f)  * float3(exp(_S2 / 8.0f)) ;
    *scatterR_0 = _S4;
    *scatterM_0 = 0.0039960001595318317f * dM_0;
    *extinction_0 = _S4 + float3((0.0083959996700286865f * dM_0))  + float3(0.64999997615814209f, 1.8810000419616699f, 0.085000000894069672f) * float3(0.0010000000474974513f)  * float3(_S3) ;
    return;
}

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct SkyUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 invViewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 weather_0;
    float4 moonDirection_0;
    float4 night_0;
    float4 moonPhase_0;
};

struct KernelContext_0
{
    texture2d<float, access::write> lutOut_0;
    SkyUniforms_natural_0 constant* u_0;
    sampler linearClamp_0;
    texture2d<float, access::sample> transmittance_0;
};

float3 sunTransmittance_0(float r_0, float cosZenith_0, texture2d<float, access::sample> lut_0, KernelContext_0 thread* kernelContext_0)
{
    return ((lut_0).sample((kernelContext_0->linearClamp_0), (float2(cosZenith_0 * 0.5f + 0.5f, (r_0 - 6360.0f) / 100.0f)), level((0.0f)))).xyz;
}

float3 scatterLight_0(float3 p_0, float r_1, float3 dir_1, float3 lightDir_0, float intensity_0, float3 sR_0, float sM_0, texture2d<float, access::sample> transmittance_1, KernelContext_0 thread* kernelContext_1)
{
    if(intensity_0 <= 0.0f)
    {
        return float3(0.0f) ;
    }
    float cosTheta_0 = dot(dir_1, lightDir_0);
    float _S5 = 1.0f + cosTheta_0 * cosTheta_0;
    float phaseR_0 = 0.059683103114366531f * _S5;
    float phaseM_0 = 0.11936620622873306f * (0.35999995470046997f * _S5) / (2.6400001049041748f * pow(1.6400001049041748f - 1.6000000238418579f * cosTheta_0, 1.5f));
    float3 _S6 = sunTransmittance_0(r_1, dot(p_0 / float3(r_1) , lightDir_0), transmittance_1, kernelContext_1);
    return (sR_0 * float3(phaseR_0)  + float3((sM_0 * phaseM_0))  + (sR_0 + float3(sM_0) ) * float3(0.047746483236551285f) ) * _S6 * float3(intensity_0) ;
}

[[kernel]] void sky_view_lut(uint3 gid_0 [[thread_position_in_grid]], texture2d<float, access::write> lutOut_1 [[texture(0)]], SkyUniforms_natural_0 constant* u_1 [[buffer(0)]], sampler linearClamp_1 [[sampler(0)]], texture2d<float, access::sample> transmittance_2 [[texture(1)]])
{
    thread KernelContext_0 kernelContext_2;
    (&kernelContext_2)->lutOut_0 = lutOut_1;
    (&kernelContext_2)->u_0 = u_1;
    (&kernelContext_2)->linearClamp_0 = linearClamp_1;
    (&kernelContext_2)->transmittance_0 = transmittance_2;
    uint2 gid_1 = gid_0.xy;
    thread uint width_0;
    thread uint height_1;
    (*((&width_0)) = (lutOut_1).get_width(0)),(*((&height_1)) = (lutOut_1).get_height(0));
    bool _S7;
    if((gid_1.x) >= width_0)
    {
        _S7 = true;
    }
    else
    {
        _S7 = (gid_1.y) >= height_1;
    }
    if(_S7)
    {
        return;
    }
    float2 uv_0 = (float2(gid_1) + float2(0.5f) ) / float2(float(width_0), float(height_1));
    float vc_0 = uv_0.y - 0.5f;
    float _S8 = 2.0f * vc_0;
    float lat_0 = float((int(sign((vc_0))))) * _S8 * _S8 * 1.5707963705062866f;
    float az_0 = uv_0.x * 2.0f * 3.1415927410125732f;
    float _S9 = cos(lat_0);
    float _S10 = sin(lat_0);
    float3 dir_2 = float3(_S9 * cos(az_0), _S10, _S9 * sin(az_0));
    float3 sun_0 = normalize((&kernelContext_2)->u_0->sunDirection_0.xyz);
    float3 moon_0 = normalize((&kernelContext_2)->u_0->moonDirection_0.xyz);
    float sunI_0 = (&kernelContext_2)->u_0->weather_0.w;
    float moonI_0 = (&kernelContext_2)->u_0->moonDirection_0.w;
    float3 pos_1 = float3(0.0f, 6360.0f + (max((&kernelContext_2)->u_0->cameraPosition_0.y * 0.0010000000474974513f, 0.0f) + 0.0020000000949949026f), 0.0f);
    float tGround_0 = raySphere_0(pos_1, dir_2, 6360.0f, true);
    bool _S11 = tGround_0 > 0.0f;
    float _S12;
    if(_S11)
    {
        _S12 = tGround_0;
    }
    else
    {
        _S12 = raySphere_0(pos_1, dir_2, 6460.0f, false);
    }
    float3 _S13 = float3(0.0f) ;
    float3 _S14 = float3(1.0f) ;
    float tPrev_0 = 0.0f;
    int i_0 = int(0);
    float3 throughput_0 = _S14;
    float3 radiance_0 = _S13;
    for(;;)
    {
        if(i_0 < int(32))
        {
        }
        else
        {
            break;
        }
        float f_0 = (float(i_0) + 1.0f) / 32.0f;
        float t_0 = _S12 * f_0 * f_0;
        float dt_0 = t_0 - tPrev_0;
        float3 p_1 = pos_1 + dir_2 * float3((tPrev_0 + 0.5f * dt_0)) ;
        float r_2 = length(p_1);
        thread float3 sR_1;
        thread float3 ext_0;
        thread float sM_1;
        mediumAt_0(r_2 - 6360.0f, &sR_1, &sM_1, &ext_0);
        float3 _S15 = scatterLight_0(p_1, r_2, dir_2, sun_0, sunI_0, sR_1, sM_1, (&kernelContext_2)->transmittance_0, &kernelContext_2);
        float3 _S16 = scatterLight_0(p_1, r_2, dir_2, moon_0, moonI_0, sR_1, sM_1, (&kernelContext_2)->transmittance_0, &kernelContext_2);
        float3 stepT_0 = exp(- ext_0 * float3(dt_0) );
        float3 radiance_1 = radiance_0 + throughput_0 * (_S15 + _S16) * (float3(1.0f)  - stepT_0) / max(ext_0, float3(9.99999997475242708e-07f) );
        float3 throughput_1 = throughput_0 * stepT_0;
        int _S17 = i_0 + int(1);
        tPrev_0 = t_0;
        i_0 = _S17;
        throughput_0 = throughput_1;
        radiance_0 = radiance_1;
    }
    if(_S11)
    {
        float3 groundAlbedo_0 = float3(0.070000000298023224f, 0.085000000894069672f, 0.05000000074505806f);
        float3 up_0 = normalize(pos_1 + dir_2 * float3(tGround_0) );
        float cs_0 = dot(up_0, sun_0);
        float cm_0 = dot(up_0, moon_0);
        float3 _S18 = sunTransmittance_0(6360.0f, cs_0, (&kernelContext_2)->transmittance_0, &kernelContext_2);
        float3 _S19 = _S18 * float3((saturate(cs_0) + 0.15000000596046448f * saturate(cs_0 + 0.20000000298023224f)))  * float3(sunI_0) ;
        float3 _S20 = sunTransmittance_0(6360.0f, cm_0, (&kernelContext_2)->transmittance_0, &kernelContext_2);
        radiance_0 = radiance_0 + throughput_0 * groundAlbedo_0 / float3(3.1415927410125732f)  * (_S19 + _S20 * float3((saturate(cm_0) + 0.15000000596046448f))  * float3(moonI_0) );
    }
    float aboveHorizon_0 = smoothstep(-0.079999998211860657f, 0.019999999552965164f, _S10);
    (&kernelContext_2)->lutOut_0.write(float4(mix(radiance_0 + float3(0.0010000000474974513f, 0.00139999995008111f, 0.00279999990016222f) * float3(saturate(_S10 * 3.0f + 0.30000001192092896f)) , float3(0.93000000715255737f, 0.95999997854232788f, 1.0f) * float3((&kernelContext_2)->u_0->weather_0.y)  * float3((0.69999998807907104f + 0.30000001192092896f * saturate(_S10 * 2.0f + 0.40000000596046448f))) , float3(((&kernelContext_2)->u_0->weather_0.x * aboveHorizon_0)) ) * float3((1.0f - (&kernelContext_2)->u_0->weather_0.x * (1.0f - aboveHorizon_0) * 0.69999998807907104f))  + float3(0.69999998807907104f, 0.75f, 1.0f) * float3((&kernelContext_2)->u_0->weather_0.z)  * float3((&kernelContext_2)->u_0->weather_0.w)  * float3(0.039999999105930328f) , 1.0f),gid_1);
    return;
}
} // namespace sky_view_lut

namespace sky_vertex {
struct sky_vertex_Result_0
{
    float4 position_0 [[position]];
    float2 ndc_0 [[user(_SLANG_ATTR)]];
};

struct SkyOut_0
{
    float4 position_1;
    float2 ndc_1;
};

[[vertex]] sky_vertex_Result_0 sky_vertex(uint vid_0 [[vertex_id]])
{
    float2 p_0 = float2(float((vid_0 << 1U) & 2U), float(vid_0 & 2U)) * float2(2.0f)  - float2(1.0f) ;
    thread SkyOut_0 o_0;
    (&o_0)->position_1 = float4(p_0, 1.0f, 1.0f);
    (&o_0)->ndc_1 = p_0;
    thread sky_vertex_Result_0 _S1;
    (&_S1)->position_0 = o_0.position_1;
    (&_S1)->ndc_0 = o_0.ndc_1;
    return _S1;
}
} // namespace sky_vertex

namespace sky_fragment {
struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct SkyUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 invViewProjection_0;
    float4 cameraPosition_0;
    float4 sunDirection_0;
    float4 sunColor_0;
    float4 weather_0;
    float4 moonDirection_0;
    float4 night_0;
    float4 moonPhase_0;
};

struct KernelContext_0
{
    SkyUniforms_natural_0 constant* u_0;
    sampler skySampler_0;
    texture2d<float, access::sample> skyView_0;
};

float3 sampleSky_0(float3 dir_0, float3 sunDir_0, texture2d<float, access::sample> skyView_1, KernelContext_0 thread* kernelContext_0)
{
    float lat_0 = asin(clamp(dir_0.y, -1.0f, 1.0f));
    return ((skyView_1).sample((kernelContext_0->skySampler_0), (float2(atan2(dir_0.z, dir_0.x) / 6.2831854820251465f, 0.5f + 0.5f * float((int(sign((lat_0))))) * sqrt(abs(lat_0) / 1.5707963705062866f))), level((0.0f)))).xyz;
}

float4 hash4_0(int3 c_0)
{
    uint4 _S1 = uint4((as_type<uint3>((c_0))), 1759714724U) * uint4(1664525U)  + uint4(1013904223U) ;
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

float milkyWayBand_0(float3 d_0)
{
    float lat_1 = dot(d_0, normalize(float3(0.36000001430511475f, 0.47999998927116394f, -0.80000001192092896f)));
    return exp(- lat_1 * lat_1 / 0.017999999225139618f);
}

float3 starField_0(float3 d_1, float time_0)
{
    float3 p_0 = d_1 * float3(260.0f) ;
    float3 _S3 = floor(p_0);
    float3 f_0 = p_0 - _S3;
    float4 h_0 = hash4_0(int3(_S3));
    float _S4 = h_0.x;
    if(_S4 > (0.039999999105930328f + 0.15999999642372131f * milkyWayBand_0(d_1)))
    {
        return float3(0.0f) ;
    }
    float3 _S5 = f_0 - (float3(0.25f)  + h_0.yzw * float3(0.5f) );
    float dist2_0 = dot(_S5, _S5);
    float brightness_0 = 0.20000000298023224f + pow(h_0.y, 8.0f) * 6.0f;
    float brightness_1;
    if(_S4 > 0.039999999105930328f)
    {
        brightness_1 = brightness_0 * 0.34999999403953552f;
    }
    else
    {
        brightness_1 = brightness_0;
    }
    float _S6 = h_0.z;
    return mix(float3(1.0f, 0.81999999284744263f, 0.62000000476837158f), float3(0.72000002861022949f, 0.8399999737739563f, 1.0f), float3(_S6) ) * float3(brightness_1)  * float3((0.75f + 0.25f * sin(time_0 * (3.0f + _S6 * 5.0f) + h_0.w * 40.0f)))  * float3(exp(- dist2_0 * 18.0f))  * float3(0.019999999552965164f) ;
}

float valueNoise_0(float3 p_1)
{
    float3 i_0 = floor(p_1);
    float3 f_1 = p_1 - i_0;
    float3 u_1 = f_1 * f_1 * (float3(3.0f)  - float3(2.0f)  * f_1);
    int3 _S7 = int3(i_0);
    float _S8 = u_1.x;
    float _S9 = u_1.y;
    return mix(mix(mix(hash4_0(_S7).x, hash4_0(_S7 + int3(int(1), int(0), int(0))).x, _S8), mix(hash4_0(_S7 + int3(int(0), int(1), int(0))).x, hash4_0(_S7 + int3(int(1), int(1), int(0))).x, _S8), _S9), mix(mix(hash4_0(_S7 + int3(int(0), int(0), int(1))).x, hash4_0(_S7 + int3(int(1), int(0), int(1))).x, _S8), mix(hash4_0(_S7 + int3(int(0), int(1), int(1))).x, hash4_0(_S7 + int3(int(1), int(1), int(1))).x, _S8), _S9), u_1.z);
}

float fbm3_0(float3 p_2, int octaves_0)
{
    int i_1 = int(0);
    float amp_0 = 0.5f;
    float3 _S10 = p_2;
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
        float sum_1 = sum_0 + amp_0 * valueNoise_0(_S10);
        float3 _S11 = _S10 * float3(2.0299999713897705f) ;
        float amp_1 = amp_0 * 0.5f;
        i_1 = i_1 + int(1);
        amp_0 = amp_1;
        _S10 = _S11;
        sum_0 = sum_1;
    }
    return sum_0;
}

float3 milkyWay_0(float3 d_2)
{
    float band_0 = milkyWayBand_0(d_2);
    if(band_0 < 0.0099999997764825821f)
    {
        return float3(0.0f) ;
    }
    float core_0 = pow(saturate(dot(d_2, normalize(float3(0.80000001192092896f, 0.25999999046325684f, 0.54000002145767212f))) * 0.5f + 0.5f), 4.0f);
    float clouds_0 = fbm3_0(d_2 * float3(11.0f) , int(5));
    return mix(float3(0.69999998807907104f, 0.77999997138977051f, 1.0f), float3(1.0f, 0.87999999523162842f, 0.69999998807907104f), float3(core_0) ) * float3((band_0 * (0.20000000298023224f + 1.6000000238418579f * clouds_0 * clouds_0) * (1.0f - 0.85000002384185791f * (smoothstep(0.41999998688697815f, 0.62000000476837158f, fbm3_0(d_2 * float3(5.0f)  + float3(3.0999999046325684f) , int(4))) * exp(- pow((dot(d_2, normalize(float3(0.36000001430511475f, 0.47999998927116394f, -0.80000001192092896f))) - 0.019999999552965164f) / 0.045000001788139343f, 2.0f)))) * (1.0f - 0.55000001192092896f * smoothstep(0.40000000596046448f, 0.64999997615814209f, fbm3_0(d_2 * float3(18.0f)  + float3(7.6999998092651367f) , int(4)))) * (0.5f + 1.6000000238418579f * core_0)))  * float3(0.008999999612569809f) ;
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct pixelInput_0
{
    float2 ndc_0 [[user(_SLANG_ATTR)]];
};

[[fragment]] pixelOutput_0 sky_fragment(pixelInput_0 _S12 [[stage_in]], float4 position_0 [[position]], SkyUniforms_natural_0 constant* u_2 [[buffer(0)]], sampler skySampler_1 [[sampler(2)]], texture2d<float, access::sample> skyView_2 [[texture(0)]])
{
    thread KernelContext_0 kernelContext_1;
    (&kernelContext_1)->u_0 = u_2;
    (&kernelContext_1)->skySampler_0 = skySampler_1;
    (&kernelContext_1)->skyView_0 = skyView_2;
    float4 farPoint_0 = (((float4(_S12.ndc_0, 1.0f, 1.0f)) * (matrix<float,int(4),int(4)> (u_2->invViewProjection_0.data_0[int(0)][int(0)], u_2->invViewProjection_0.data_0[int(1)][int(0)], u_2->invViewProjection_0.data_0[int(2)][int(0)], u_2->invViewProjection_0.data_0[int(3)][int(0)], u_2->invViewProjection_0.data_0[int(0)][int(1)], u_2->invViewProjection_0.data_0[int(1)][int(1)], u_2->invViewProjection_0.data_0[int(2)][int(1)], u_2->invViewProjection_0.data_0[int(3)][int(1)], u_2->invViewProjection_0.data_0[int(0)][int(2)], u_2->invViewProjection_0.data_0[int(1)][int(2)], u_2->invViewProjection_0.data_0[int(2)][int(2)], u_2->invViewProjection_0.data_0[int(3)][int(2)], u_2->invViewProjection_0.data_0[int(0)][int(3)], u_2->invViewProjection_0.data_0[int(1)][int(3)], u_2->invViewProjection_0.data_0[int(2)][int(3)], u_2->invViewProjection_0.data_0[int(3)][int(3)]))));
    float3 dir_1 = normalize(farPoint_0.xyz / float3(farPoint_0.w)  - u_2->cameraPosition_0.xyz);
    float3 L_0 = normalize(u_2->sunDirection_0.xyz);
    float3 _S13 = sampleSky_0(dir_1, L_0, skyView_2, &kernelContext_1);
    float _S14 = dir_1.y;
    float airmass_0 = exp(-0.25f / max(_S14, 0.019999999552965164f));
    bool _S15;
    if(((&kernelContext_1)->u_0->night_0.x) > 0.0f)
    {
        _S15 = _S14 > 0.0f;
    }
    else
    {
        _S15 = false;
    }
    float3 color_0;
    if(_S15)
    {
        float3 axis_0 = normalize(float3(0.0f, 0.7070000171661377f, 0.7070000171661377f));
        float a_0 = (&kernelContext_1)->u_0->night_0.y;
        float _S16 = cos(a_0);
        float3 rotated_0 = dir_1 * float3(_S16)  + cross(axis_0, dir_1) * float3(sin(a_0))  + axis_0 * float3(dot(axis_0, dir_1))  * float3((1.0f - _S16)) ;
        color_0 = _S13 + (starField_0(rotated_0, (&kernelContext_1)->u_0->night_0.w) + milkyWay_0(rotated_0) * float3((1.0f - 0.85000002384185791f * (&kernelContext_1)->u_0->moonPhase_0.x * (&kernelContext_1)->u_0->moonPhase_0.x * saturate((&kernelContext_1)->u_0->moonDirection_0.y * 4.0f))) ) * float3((&kernelContext_1)->u_0->night_0.x)  * float3(airmass_0) ;
    }
    else
    {
        color_0 = _S13;
    }
    float3 M_0 = normalize((&kernelContext_1)->u_0->moonDirection_0.xyz);
    float cm_0 = dot(dir_1, M_0);
    if(cm_0 > (cos(0.012000000104308128f)))
    {
        _S15 = _S14 > 0.0f;
    }
    else
    {
        _S15 = false;
    }
    if(_S15)
    {
        float3 q_0 = (dir_1 - M_0 * float3(cm_0) ) / float3(sin(0.012000000104308128f)) ;
        float r2_0 = saturate(dot(q_0, q_0));
        color_0 = color_0 + float3(0.89999997615814209f, 0.92000001668930054f, 1.0f) * float3(((smoothstep(-0.029999999329447746f, 0.05000000074505806f, dot(normalize(q_0 - M_0 * float3(sqrt(1.0f - r2_0)) ), L_0)) * 0.15999999642372131f + 0.0012000000569969416f) * (0.72000002861022949f + 0.2800000011920929f * smoothstep(0.34999999403953552f, 0.64999997615814209f, valueNoise_0(q_0 * float3(6.0f)  + float3(11.0f) ))) * smoothstep(1.0f, 0.93000000715255737f, sqrt(r2_0))))  * float3(airmass_0)  * float3((&kernelContext_1)->u_0->night_0.z) ;
    }
    float sunCos_0 = cos(0.0046500000171363354f);
    float c_1 = dot(dir_1, L_0);
    if(c_1 > sunCos_0)
    {
        _S15 = _S14 > 0.0f;
    }
    else
    {
        _S15 = false;
    }
    if(_S15)
    {
        color_0 = color_0 + (&kernelContext_1)->u_0->sunColor_0.xyz * float3(60.0f)  * float3(pow(sqrt(saturate((c_1 - sunCos_0) / (1.0f - sunCos_0))), 0.44999998807907104f))  * float3(u_2->sunDirection_0.w) ;
    }
    pixelOutput_0 _S17 = { float4(color_0, 1.0f) };
    return _S17;
}
} // namespace sky_fragment
