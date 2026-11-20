// Generated from Shaders/Post.slang by Scripts/build_shaders.py. Do not edit:
// change the .slang file and run the script again.
#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

namespace average_luminance {
uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

struct KernelContext_0
{
    texture2d<float, access::sample> hdr_0;
    float device* result_0;
    array<float, int(256)> threadgroup* partial_0;
};

[[kernel]] void average_luminance(uint3 tpos3_0 [[thread_position_in_threadgroup]], texture2d<float, access::sample> hdr_1 [[texture(0)]], float device* result_1 [[buffer(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->hdr_0 = hdr_1;
    (&kernelContext_0)->result_0 = result_1;
    threadgroup array<float, int(256)> partial_1;
    (&kernelContext_0)->partial_0 = &partial_1;
    uint sv_groupindex_0 = (tpos3_0[int(2)] * 16U + tpos3_0[int(1)]) * 16U + tpos3_0[int(0)];
    uint2 _S1 = tpos3_0.xy;
    float2 _S2 = float2(textureSize_0(hdr_1));
    int j_0 = int(0);
    float sum_0 = 0.0f;
    for(;;)
    {
        if(j_0 < int(4))
        {
        }
        else
        {
            break;
        }
        int i_0 = int(0);
        for(;;)
        {
            if(i_0 < int(4))
            {
            }
            else
            {
                break;
            }
            int3 _S3 = int3(uint3(uint2((float2(_S1 * uint2(4U)  + uint2(uint(i_0), uint(j_0))) + float2(0.5f) ) / float2(64.0f)  * _S2), 0U));
            float sum_1 = sum_0 + log(clamp(dot((((&kernelContext_0)->hdr_0).read(vec<uint,2>(((_S3)).xy), uint(((_S3)).z))).xyz, float3(0.2125999927520752f, 0.71520000696182251f, 0.072200000286102295f)), 9.9999997473787516e-05f, 10000.0f));
            i_0 = i_0 + int(1);
            sum_0 = sum_1;
        }
        j_0 = j_0 + int(1);
    }
    (*(&kernelContext_0)->partial_0)[sv_groupindex_0] = sum_0;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint stride_0 = 128U;
    for(;;)
    {
        if(stride_0 > 0U)
        {
        }
        else
        {
            break;
        }
        if(sv_groupindex_0 < stride_0)
        {
            (*(&kernelContext_0)->partial_0)[sv_groupindex_0] = (*(&kernelContext_0)->partial_0)[sv_groupindex_0] + (*(&kernelContext_0)->partial_0)[sv_groupindex_0 + stride_0];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        stride_0 = stride_0 >> 1U;
    }
    if(sv_groupindex_0 == 0U)
    {
        *((&kernelContext_0)->result_0+int(0)) = exp((*(&kernelContext_0)->partial_0)[int(0)] / 4096.0f);
    }
    return;
}
} // namespace average_luminance

namespace post_vertex {
struct post_vertex_Result_0
{
    float4 position_0 [[position]];
};

struct FullscreenOut_0
{
    float4 position_1;
};

[[vertex]] post_vertex_Result_0 post_vertex(uint vid_0 [[vertex_id]])
{
    thread FullscreenOut_0 o_0;
    (&o_0)->position_1 = float4(float2(float((vid_0 << 1U) & 2U), float(vid_0 & 2U)) * float2(2.0f)  - float2(1.0f) , 0.0f, 1.0f);
    thread post_vertex_Result_0 _S1;
    (&_S1)->position_0 = o_0.position_1;
    return _S1;
}
} // namespace post_vertex

namespace taa_fragment {
uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float luma_0(float3 c_0)
{
    return dot(c_0, float3(0.2125999927520752f, 0.71520000696182251f, 0.072200000286102295f));
}

float3 compress_0(float3 c_1)
{
    return c_1 / float3((1.0f + luma_0(c_1))) ;
}

float3 toYCoCg_0(float3 c_2)
{
    float _S1 = c_2.x;
    float _S2 = 0.5f * c_2.y;
    float _S3 = c_2.z;
    float _S4 = 0.25f * _S3;
    return float3(0.25f * _S1 + _S2 + _S4, 0.5f * _S1 - 0.5f * _S3, -0.25f * _S1 + _S2 - _S4);
}

float3 sampleCatmullRom_0(texture2d<float, access::sample> tex_0, sampler s_0, float2 uv_0, float2 size_0)
{
    float2 pos_0 = uv_0 * size_0;
    float2 _S5 = float2(0.5f) ;
    float2 t1_0 = floor(pos_0 - _S5) + _S5;
    float2 f_0 = pos_0 - t1_0;
    float2 _S6 = _S5 * f_0;
    float2 _S7 = float2(1.0f) ;
    float2 _S8 = float2(-0.5f) ;
    float2 w0_0 = f_0 * (_S8 + f_0 * (_S7 - _S6));
    float2 _S9 = f_0 * f_0;
    float2 _S10 = float2(1.5f)  * f_0;
    float2 _S11 = float2(2.0f) ;
    float2 w2_0 = f_0 * (_S5 + f_0 * (_S11 - _S10));
    float2 w3_0 = _S9 * (_S8 + _S6);
    float2 w12_0 = _S7 + _S9 * (float2(-2.5f)  + _S10) + w2_0;
    float2 t12_0 = (t1_0 + w2_0 / w12_0) / size_0;
    float2 t0_0 = (t1_0 - _S7) / size_0;
    float2 t3_0 = (t1_0 + _S11) / size_0;
    float _S12 = t12_0.x;
    float _S13 = w12_0.x;
    float _S14 = _S13 * w0_0.y;
    float _S15 = t12_0.y;
    float _S16 = w12_0.y;
    float _S17 = w0_0.x * _S16;
    float _S18 = _S13 * _S16;
    float _S19 = w3_0.x * _S16;
    float _S20 = _S13 * w3_0.y;
    return max((((tex_0).sample((s_0), (float2(_S12, t0_0.y)))).xyz * float3(_S14)  + ((tex_0).sample((s_0), (float2(t0_0.x, _S15)))).xyz * float3(_S17)  + ((tex_0).sample((s_0), (t12_0))).xyz * float3(_S18)  + ((tex_0).sample((s_0), (float2(t3_0.x, _S15)))).xyz * float3(_S19)  + ((tex_0).sample((s_0), (float2(_S12, t3_0.y)))).xyz * float3(_S20) ) / float3((_S14 + _S17 + _S18 + _S19 + _S20)) , float3(0.0f) );
}

float3 clipToBox_0(float3 c_3, float3 boxMin_0, float3 boxMax_0)
{
    float3 _S21 = float3(0.5f) ;
    float3 center_0 = _S21 * (boxMax_0 + boxMin_0);
    float3 offset_0 = c_3 - center_0;
    float3 ratio_0 = abs(offset_0 / (_S21 * (boxMax_0 - boxMin_0) + float3(9.9999997473787516e-06f) ));
    float _S22 = max(ratio_0.x, max(ratio_0.y, ratio_0.z));
    float3 _S23;
    if(_S22 > 1.0f)
    {
        _S23 = center_0 + offset_0 / float3(_S22) ;
    }
    else
    {
        _S23 = c_3;
    }
    return _S23;
}

float3 fromYCoCg_0(float3 c_4)
{
    float _S24 = c_4.x;
    float _S25 = c_4.y;
    float _S26 = c_4.z;
    return float3(_S24 + _S25 - _S26, _S24 + _S26, _S24 - _S25 - _S26);
}

float3 uncompress_0(float3 c_5)
{
    return c_5 / float3(max(1.0f - luma_0(c_5), 9.9999997473787516e-05f)) ;
}

struct TAAOut_0
{
    float4 history_0 [[color(0)]];
    float4 display_0 [[color(1)]];
};

struct _MatrixStorage_float4x4_ColMajornatural_0
{
    array<float4, int(4)> data_0;
};

struct TAAUniforms_natural_0
{
    _MatrixStorage_float4x4_ColMajornatural_0 invViewProjection_0;
    _MatrixStorage_float4x4_ColMajornatural_0 prevViewProjection_0;
    float4 params_0;
};

struct KernelContext_0
{
    texture2d<float, access::sample> history_1;
    texture2d<float, access::sample> current_0;
    TAAUniforms_natural_0 constant* taa_0;
    sampler linearClamp_0;
    texture2d<float, access::sample> depth_0;
};

[[fragment]] TAAOut_0 taa_fragment(float4 position_0 [[position]], texture2d<float, access::sample> history_2 [[texture(1)]], texture2d<float, access::sample> current_1 [[texture(0)]], TAAUniforms_natural_0 constant* taa_1 [[buffer(0)]], sampler linearClamp_1 [[sampler(0)]], texture2d<float, access::sample> depth_1 [[texture(2)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->history_1 = history_2;
    (&kernelContext_0)->current_0 = current_1;
    (&kernelContext_0)->taa_0 = taa_1;
    (&kernelContext_0)->linearClamp_0 = linearClamp_1;
    (&kernelContext_0)->depth_0 = depth_1;
    float2 _S27 = float2(textureSize_0(history_2));
    float2 _S28 = float2(textureSize_0(current_1));
    float2 uv_1 = position_0.xy / _S27;
    int2 _S29 = int2(uv_1 * _S28);
    int2 last_0 = int2(_S28) - int2(int(1)) ;
    float3 _S30 = float3(0.0f) ;
    int y_0 = int(-1);
    float3 m1_0 = _S30;
    float3 m2_0 = _S30;
    for(;;)
    {
        if(y_0 <= int(1))
        {
        }
        else
        {
            break;
        }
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
            int3 _S31 = int3(uint3(uint2(clamp(_S29 + int2(x_0, y_0), int2(int(0)) , last_0)), 0U));
            float3 c_6 = toYCoCg_0(compress_0((((&kernelContext_0)->current_0).read(vec<uint,2>(((_S31)).xy), uint(((_S31)).z))).xyz));
            float3 m1_1 = m1_0 + c_6;
            float3 m2_1 = m2_0 + c_6 * c_6;
            x_0 = x_0 + int(1);
            m1_0 = m1_1;
            m2_0 = m2_1;
        }
        y_0 = y_0 + int(1);
    }
    float3 _S32 = float3(9.0f) ;
    float3 mean_0 = m1_0 / _S32;
    float3 sigma_0 = sqrt(max(m2_0 / _S32 - mean_0 * mean_0, _S30));
    float3 center_1 = toYCoCg_0(compress_0((((&kernelContext_0)->current_0).sample(((&kernelContext_0)->linearClamp_0), (uv_1 + float2(- (&kernelContext_0)->taa_0->params_0.z, (&kernelContext_0)->taa_0->params_0.w) / _S28))).xyz));
    int3 _S33 = int3(uint3(uint2(clamp(_S29, int2(int(0)) , last_0)), 0U));
    float4 world_0 = (((float4(uv_1.x * 2.0f - 1.0f, 1.0f - uv_1.y * 2.0f, (((&kernelContext_0)->depth_0).read(vec<uint,2>(((_S33)).xy), uint(((_S33)).z)).x), 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->taa_0->invViewProjection_0.data_0[int(3)][int(3)]))));
    float4 prev_0 = (((float4(world_0.xyz / float3(world_0.w) , 1.0f)) * (matrix<float,int(4),int(4)> ((&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(0)][int(0)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(1)][int(0)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(2)][int(0)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(3)][int(0)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(0)][int(1)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(1)][int(1)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(2)][int(1)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(3)][int(1)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(0)][int(2)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(1)][int(2)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(2)][int(2)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(3)][int(2)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(0)][int(3)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(1)][int(3)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(2)][int(3)], (&kernelContext_0)->taa_0->prevViewProjection_0.data_0[int(3)][int(3)]))));
    float _S34 = prev_0.w;
    float2 prevUV_0 = float2(prev_0.x / _S34 * 0.5f + 0.5f, 0.5f - prev_0.y / _S34 * 0.5f);
    bool valid_0;
    if(((&kernelContext_0)->taa_0->params_0.y) > 0.5f)
    {
        valid_0 = _S34 > 0.0f;
    }
    else
    {
        valid_0 = false;
    }
    if(valid_0)
    {
        valid_0 = all(prevUV_0 >= (float2(0.0f) ));
    }
    else
    {
        valid_0 = false;
    }
    if(valid_0)
    {
        valid_0 = all(prevUV_0 <= (float2(1.0f) ));
    }
    else
    {
        valid_0 = false;
    }
    float3 result_0;
    if(valid_0)
    {
        float3 _S35 = float3(1.25f)  * sigma_0;
        result_0 = mix(clipToBox_0(toYCoCg_0(compress_0(sampleCatmullRom_0((&kernelContext_0)->history_1, (&kernelContext_0)->linearClamp_0, prevUV_0, _S27))), mean_0 - _S35, mean_0 + _S35), center_1, float3((&kernelContext_0)->taa_0->params_0.x) );
    }
    else
    {
        result_0 = center_1;
    }
    thread TAAOut_0 o_0;
    float4 _S36 = float4(uncompress_0(max(fromYCoCg_0(result_0), _S30)), 1.0f);
    (&o_0)->history_0 = _S36;
    (&o_0)->display_0 = _S36;
    return o_0;
}
} // namespace taa_fragment

namespace bloom_downsample {
float3 bloomTap_0(texture2d<float, access::sample> t_0, sampler s_0, float2 uv_0)
{
    return min(((t_0).sample((s_0), (uv_0))).xyz, float3(256.0f) );
}

float luma_0(float3 c_0)
{
    return dot(c_0, float3(0.2125999927520752f, 0.71520000696182251f, 0.072200000286102295f));
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct BloomParams_0
{
    float4 source_0;
    float4 target_0;
};

struct KernelContext_0
{
    BloomParams_0 constant* bloomParams_0;
    texture2d<float, access::sample> src_0;
    sampler linearClamp_0;
};

[[fragment]] pixelOutput_0 bloom_downsample(float4 position_0 [[position]], BloomParams_0 constant* bloomParams_1 [[buffer(0)]], texture2d<float, access::sample> src_1 [[texture(0)]], sampler linearClamp_1 [[sampler(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->bloomParams_0 = bloomParams_1;
    (&kernelContext_0)->src_0 = src_1;
    (&kernelContext_0)->linearClamp_0 = linearClamp_1;
    float2 uv_1 = position_0.xy * (*bloomParams_1).target_0.xy;
    float2 t_1 = (*bloomParams_1).source_0.zw;
    float3 b_0 = bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(0.0f, 2.0f));
    float3 d_0 = bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(-2.0f, 0.0f));
    float3 e_0 = bloomTap_0(src_1, linearClamp_1, uv_1);
    float3 f_0 = bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(2.0f, 0.0f));
    float3 h_0 = bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(0.0f, -2.0f));
    float3 _S1 = float3(0.25f) ;
    float3 g0_0 = (bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(-1.0f, 1.0f)) + bloomTap_0(src_1, linearClamp_1, uv_1 + t_1) + bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(-1.0f, -1.0f)) + bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(1.0f, -1.0f))) * _S1;
    float3 g1_0 = (bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(-2.0f, 2.0f)) + b_0 + d_0 + e_0) * _S1;
    float3 g2_0 = (b_0 + bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(2.0f, 2.0f)) + e_0 + f_0) * _S1;
    float3 g3_0 = (d_0 + e_0 + bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(-2.0f, -2.0f)) + h_0) * _S1;
    float3 g4_0 = (e_0 + f_0 + h_0 + bloomTap_0(src_1, linearClamp_1, uv_1 + t_1 * float2(2.0f, -2.0f))) * _S1;
    float3 result_0;
    if(((*bloomParams_1).source_0.x) > 0.5f)
    {
        float w0_0 = 0.5f / (1.0f + luma_0(g0_0) / 16.0f);
        float w1_0 = 0.125f / (1.0f + luma_0(g1_0) / 16.0f);
        float w2_0 = 0.125f / (1.0f + luma_0(g2_0) / 16.0f);
        float w3_0 = 0.125f / (1.0f + luma_0(g3_0) / 16.0f);
        float w4_0 = 0.125f / (1.0f + luma_0(g4_0) / 16.0f);
        result_0 = (g0_0 * float3(w0_0)  + g1_0 * float3(w1_0)  + g2_0 * float3(w2_0)  + g3_0 * float3(w3_0)  + g4_0 * float3(w4_0) ) / float3((w0_0 + w1_0 + w2_0 + w3_0 + w4_0)) ;
    }
    else
    {
        result_0 = g0_0 * float3(0.5f)  + (g1_0 + g2_0 + g3_0 + g4_0) * float3(0.125f) ;
    }
    pixelOutput_0 _S2 = { float4(result_0, 1.0f) };
    return _S2;
}
} // namespace bloom_downsample

namespace bloom_upsample {
struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct BloomParams_0
{
    float4 source_0;
    float4 target_0;
};

struct KernelContext_0
{
    BloomParams_0 constant* bloomParams_0;
    texture2d<float, access::sample> src_0;
    sampler linearClamp_0;
};

[[fragment]] pixelOutput_0 bloom_upsample(float4 position_0 [[position]], BloomParams_0 constant* bloomParams_1 [[buffer(0)]], texture2d<float, access::sample> src_1 [[texture(0)]], sampler linearClamp_1 [[sampler(0)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->bloomParams_0 = bloomParams_1;
    (&kernelContext_0)->src_0 = src_1;
    (&kernelContext_0)->linearClamp_0 = linearClamp_1;
    float2 uv_0 = position_0.xy * (*bloomParams_1).target_0.xy;
    float2 t_0 = (*bloomParams_1).source_0.zw * float2((*bloomParams_1).source_0.y) ;
    float _S1 = t_0.x;
    float _S2 = - _S1;
    float _S3 = t_0.y;
    float _S4 = - _S3;
    pixelOutput_0 _S5 = { float4((((src_1).sample((linearClamp_1), (uv_0))).xyz * float3(4.0f)  + (((src_1).sample((linearClamp_1), (uv_0 + float2(_S2, 0.0f)))).xyz + ((src_1).sample((linearClamp_1), (uv_0 + float2(_S1, 0.0f)))).xyz + ((src_1).sample((linearClamp_1), (uv_0 + float2(0.0f, _S4)))).xyz + ((src_1).sample((linearClamp_1), (uv_0 + float2(0.0f, _S3)))).xyz) * float3(2.0f)  + (((src_1).sample((linearClamp_1), (uv_0 + float2(_S2, _S4)))).xyz + ((src_1).sample((linearClamp_1), (uv_0 + float2(_S1, _S4)))).xyz + ((src_1).sample((linearClamp_1), (uv_0 + float2(_S2, _S3)))).xyz + ((src_1).sample((linearClamp_1), (uv_0 + float2(_S1, _S3)))).xyz)) / float3(16.0f) , 1.0f) };
    return _S5;
}
} // namespace bloom_upsample

namespace tonemap_fragment {
uint2 textureSize_0(texture2d<float, access::sample> t_0)
{
    thread uint w_0;
    thread uint h_0;
    (*((&w_0)) = (t_0).get_width(0)),(*((&h_0)) = (t_0).get_height(0));
    return uint2(w_0, h_0);
}

float luma_0(float3 c_0)
{
    return dot(c_0, float3(0.2125999927520752f, 0.71520000696182251f, 0.072200000286102295f));
}

float3 acesFitted_0(float3 c_1)
{
    float3 _S1 = (((matrix<float,int(3),int(3)> (float3(0.59719002246856689f, 0.075999997556209564f, 0.028400000184774399f), float3(0.35457998514175415f, 0.9083399772644043f, 0.1338299959897995f), float3(0.048229999840259552f, 0.01565999910235405f, 0.83776998519897461f))) * (c_1)));
    return saturate((((matrix<float,int(3),int(3)> (float3(1.6047500371932983f, -0.10208000242710114f, -0.0032699999865144491f), float3(-0.53108000755310059f, 1.1081299781799316f, -0.072760000824928284f), float3(-0.073669999837875366f, -0.0060499999672174454f, 1.0760200023651123f))) * ((_S1 * (_S1 + float3(0.024578599259257317f) ) - float3(9.053700341610238e-05f) ) / (_S1 * (float3(0.98372900485992432f)  * _S1 + float3(0.43295100331306458f) ) + float3(0.23808099329471588f) )))));
}

float3 linearToSRGB_0(float3 c_2)
{
    return select(float3(1.0549999475479126f)  * pow(c_2, float3(0.4166666567325592f) ) - float3(0.054999999701976776f) , c_2 * float3(12.920000076293945f) , c_2 <= (float3(0.0031308000907301903f) ));
}

struct pixelOutput_0
{
    float4 output_0 [[color(0)]];
};

struct Grading_0
{
    float4 whiteBalance_0;
    float4 tone_0;
    float4 shadowTint_0;
    float4 highlightTint_0;
};

struct KernelContext_0
{
    texture2d<float, access::sample> hdr_0;
    float4 constant* params_0;
    texture2d<float, access::sample> bloom_0;
    sampler linearClamp_0;
    Grading_0 constant* g_0;
};

[[fragment]] pixelOutput_0 tonemap_fragment(float4 position_0 [[position]], texture2d<float, access::sample> hdr_1 [[texture(0)]], float4 constant* params_1 [[buffer(0)]], texture2d<float, access::sample> bloom_1 [[texture(1)]], sampler linearClamp_1 [[sampler(0)]], Grading_0 constant* g_1 [[buffer(1)]])
{
    thread KernelContext_0 kernelContext_0;
    (&kernelContext_0)->hdr_0 = hdr_1;
    (&kernelContext_0)->params_0 = params_1;
    (&kernelContext_0)->bloom_0 = bloom_1;
    (&kernelContext_0)->linearClamp_0 = linearClamp_1;
    (&kernelContext_0)->g_0 = g_1;
    float2 _S2 = position_0.xy;
    int2 _S3 = int2(_S2);
    uint2 _S4 = textureSize_0(hdr_1);
    int2 last_0 = int2(_S4) - int2(int(1)) ;
    int3 _S5 = int3(uint3(uint2(_S3), 0U));
    float3 center_0 = ((hdr_1).read(vec<uint,2>(((_S5)).xy), uint(((_S5)).z))).xyz;
    int2 _S6 = int2(int(1), int(0));
    int2 _S7 = int2(int(0)) ;
    int3 _S8 = int3(uint3(uint2(clamp(_S3 + _S6, _S7, last_0)), 0U));
    int3 _S9 = int3(uint3(uint2(clamp(_S3 - _S6, _S7, last_0)), 0U));
    int2 _S10 = int2(int(0), int(1));
    int3 _S11 = int3(uint3(uint2(clamp(_S3 + _S10, _S7, last_0)), 0U));
    int3 _S12 = int3(uint3(uint2(clamp(_S3 - _S10, _S7, last_0)), 0U));
    float2 uv_0 = _S2 / float2(_S4);
    float3 c_3 = mix(max(center_0 + (center_0 - (((hdr_1).read(vec<uint,2>(((_S8)).xy), uint(((_S8)).z))).xyz + ((hdr_1).read(vec<uint,2>(((_S9)).xy), uint(((_S9)).z))).xyz + ((hdr_1).read(vec<uint,2>(((_S11)).xy), uint(((_S11)).z))).xyz + ((hdr_1).read(vec<uint,2>(((_S12)).xy), uint(((_S12)).z))).xyz) * float3(0.25f) ) * float3((*params_1).y) , center_0 * float3(0.5f) ), ((bloom_1).sample((linearClamp_1), (uv_0))).xyz / float3(max(g_1->highlightTint_0.w, 1.0f)) , float3(g_1->tone_0.w) ) * float3((*params_1).x) ;
    float _S13 = luma_0(c_3);
    float3 _S14 = float3(0.18000000715255737f) ;
    float3 c_4 = _S14 * pow(max(mix(c_3, float3(_S13)  * float3(0.62000000476837158f, 0.77999997138977051f, 1.0800000429153442f), float3(((*params_1).z * (1.0f - smoothstep(0.05000000074505806f, 0.5f, _S13)) * 0.75f)) ) * g_1->whiteBalance_0.xyz, float3(9.99999997475242708e-07f) ) / _S14, float3(g_1->tone_0.x) );
    float y_0 = luma_0(c_4);
    float2 d_0 = uv_0 - float2(0.5f) ;
    pixelOutput_0 _S15 = { float4(linearToSRGB_0(acesFitted_0(max(mix(float3(y_0) , c_4, float3(g_1->tone_0.y) ), float3(0.0f) ) * mix(g_1->shadowTint_0.xyz, g_1->highlightTint_0.xyz, float3(smoothstep(0.05000000074505806f, 1.0f, y_0)) )) * float3((1.0f - g_1->tone_0.z * smoothstep(0.15000000596046448f, 0.75f, dot(d_0, d_0) * 2.0f))) ) + float3(((fract(52.982917785644531f * fract(dot(_S2, float2(0.067110560834407806f, 0.0058371499180793762f)))) - 0.5f) / 255.0f)) , 1.0f) };
    return _S15;
}
} // namespace tonemap_fragment
